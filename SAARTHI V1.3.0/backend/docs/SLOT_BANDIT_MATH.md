# The Slot Bandit: How `rl_bias` Is Computed

How `ml/slot_bandit.py` learns from completed and abandoned tasks, and how it produces the per-hour **`rl_bias`** curve with **Thompson sampling**. All numbers in the worked examples were produced by running the actual module, not hand-picked.

> **Note (2026-11-25):** the examples below use the original settings, `HOUR_PRIOR_STD = 0.25` and an rl_bias weight of 0.15 (13.0 points per unit). The defaults are now 0.6 and 0.35 (22.6 points per unit), with a learned personal energy curve; see `PERSONAL_ENERGY_PLAN.md`. Set `HOUR_PRIOR_STD=0.25 RL_WEIGHT=0.15 PERSONAL_ENERGY=0` to reproduce these numbers exactly.

---

## 1. What problem it solves

When CP-SAT places a task, it scores every possible hour. Part of that score is a guess about whether **this user** actually gets things done at that hour. The slot bandit learns that guess from outcomes:

> *"The scheduler suggested 18:00 for this admin task, and the user completed it there"* → 18:00 looks a bit better for tasks like this.

Its output is one number per hour, $b(h) \in [-1, 1]$, where 0 means "no learned opinion".

```
 slot_preference_feedback (rewarded rows)
        │  load_slot_observations()            services/cpsat_bridge.py
        ▼
 Observations ──► weight_observations() ──► fit_posterior() ──► Posterior N(μ, Λ⁻¹)
                                                                    │ sample()  (Thompson)
                                                                    ▼
                                             SlotPolicy(θ̃) ──► bias(energy) ──► {hour: b(h)}
                                                                    │
                                              compute_slot_scores() ▼ 15% of each hour's score
                                                                  CP-SAT
```

---

## 2. Notation and constants

| Symbol | Meaning | Value in code |
|---|---|---|
| $D$ | number of features | 17 |
| $\theta \in \mathbb{R}^{D}$ | model weights (unknown) | — |
| $\varphi \in \mathbb{R}^{D}$ | feature vector of one slot | `features()` |
| $y$ | scaled reward | `reward / REWARD_SCALE` |
| $R$ | reward scale | `REWARD_SCALE = 20` |
| $\sigma^2$ | observation noise variance | `NOISE_VAR = 0.25` |
| $s_c$ | prior std of the 9 context weights | `CONTEXT_PRIOR_STD = 1.0` |
| $s_h$ | prior std of the 8 hour weights | `HOUR_PRIOR_STD = 0.25` |
| $\gamma$ | daily discount | `DAILY_DISCOUNT = 0.98` |
| $\kappa$ | strength of the learned term | `RL_KAPPA` (env var, default 1.0) |
| $e$ | task energy requirement | 0.2 (very_low) … 1.0 (peak) |
| $\tilde e$ | scaled energy $= (e - 0.6)/0.4$ | −1 … +1 |

---

## 3. The data: observations and rewards

Each time CP-SAT places a task, it writes a row to `slot_preference_feedback`. The row records the **suggested** hour $h$ and weekday $d$, and whether the user later moved the slot (`was_kept`). The nightly job `update_rl_rewards` fills in the reward once the task is resolved:

| Outcome | Raw reward $r$ | Scaled $y = r/20$ |
|---|---|---|
| completed, slot kept | +20 | **+1.00** |
| completed, slot moved | +10 | +0.50 |
| abandoned, slot kept | −5 | −0.25 |
| abandoned, slot moved | −10 | −0.50 |

An `Observation` is one rewarded row, joined to its task:

$$
o_i = (\text{task}_i,\ t_i,\ h_i,\ d_i,\ c_i,\ e_i,\ r_i)
$$

where $t_i$ is the planning run's timestamp and $c_i$ is the category. The hour is the hour the scheduler **suggested**, never where the user moved it, because the scheduler's decision is what's being judged.

---

## 4. The feature map $\varphi$

`features(hour, weekday, category, energy)` builds a 17-dimensional vector in two blocks:

$$
\varphi(h, d, c, e) =
\Big[\ \underbrace{1,\ \ w(d),\ \ \mathbf{1}_c,\ \ \tilde e}_{\text{context: 9}}\ \ \Big|\ \ \underbrace{\mathbf{g}(h),\ \ \tilde e\,\mathbf{g}(h)}_{\text{hour: 8}}\ \Big]
$$

### 4.1 Context block (9 numbers): control variables

| Term | Meaning |
|---|---|
| $1$ | intercept: the user's base completion level |
| $w(d) = \mathbb{1}[d \ge 5]$ | weekend indicator |
| $\mathbf{1}_c \in \{0,1\}^6$ | one-hot category (deep_work, admin, learning, meeting, personal, health) |
| $\tilde e = \dfrac{e - 0.6}{0.4}$ | energy, centred on *medium* and scaled to $[-1, 1]$ |

These terms soak up effects that **don't depend on the hour**: "this user finishes admin tasks less often", "weekends are worse". Without them, a category that is both often abandoned *and* usually scheduled in the evening would wrongly teach the model that *evenings* are bad.

### 4.2 Hour block (8 numbers): Fourier harmonics

The hour is encoded as the first two Fourier harmonics of the 24-hour day:

$$
\mathbf{g}(h) =
\begin{bmatrix}
\sin\!\left(\tfrac{2\pi h}{24}\right) &
\cos\!\left(\tfrac{2\pi h}{24}\right) &
\sin\!\left(\tfrac{4\pi h}{24}\right) &
\cos\!\left(\tfrac{4\pi h}{24}\right)
\end{bmatrix}^{\!\top}
\in \mathbb{R}^4
$$

Why this encoding instead of 24 one-hot hours:

1. **Periodic:** 23:00 and 00:00 are neighbours, not opposite ends of a list.
2. **Smooth:** any learned curve $\mathbf{g}(h)^\top \boldsymbol\alpha$ is a smooth function of $h$, so evidence at 18:00 also informs 17:00 and 19:00.
3. **Few parameters:** 4 numbers describe the whole day's curve instead of 24. Two harmonics allow up to **two peaks**, say morning and late evening, which is about as much shape as ~100 rows a month can support.

A useful identity used below:

$$
\|\mathbf{g}(h)\|^2 = \sin^2 + \cos^2 + \sin^2 + \cos^2 = 2 \quad \text{for every } h.
$$

The second half of the hour block is $\tilde e\,\mathbf{g}(h)$, an **energy × hour interaction**. It lets heavy and light tasks have *different* hour curves, as shown in §9.

### 4.3 Splitting $\theta$

Matching the blocks, write the weights as

$$
\theta = \big[\ \theta_{\text{ctx}} \in \mathbb{R}^9\ \big|\ \boldsymbol\alpha \in \mathbb{R}^4\ \big|\ \boldsymbol\beta \in \mathbb{R}^4\ \big]
$$

so the hour-dependent part of the prediction is $\mathbf{g}(h)^\top\boldsymbol\alpha + \tilde e\,\mathbf{g}(h)^\top\boldsymbol\beta$. In code, $[\boldsymbol\alpha\,|\,\boldsymbol\beta]$ is `theta[HOUR_TERMS]`, i.e. `theta[9:17]`.

---

## 5. Weighting the observations

### 5.1 Only the last plan counts: `weight_observations`

Every "Run scheduler" re-places every pending task and logs a fresh row. A task re-planned 3 times before completion has 3 rows, but the user only ever acted on the **last** plan. So for each task, only rows from its **latest run** are kept:

$$
\text{keep } o_i \iff t_i = \max_{j:\ \text{task}_j = \text{task}_i} t_j
$$

A task split into $k$ chunks leaves $k$ rows from that run, all with the same outcome. Each gets weight $1/k$, so a split task counts as **one** unit of evidence, the same as an unsplit task:

$$
u_i = \frac{1}{k_i}
$$

*Example (from the code):* task `x` has a row at 10:00 from two days ago and two chunk rows at 14:00 and 16:00 from today. Result: `[(14, 0.5), (16, 0.5)]`. The old 10:00 row is dropped.

### 5.2 Recency decay

Older evidence counts less. With $a_i$ = age in days of row $i$ (computed from the app clock):

$$
w_i = u_i \cdot \gamma^{a_i}, \qquad \gamma = 0.98
$$

- **Half-life:** $\gamma^{t} = \tfrac12 \Rightarrow t = \dfrac{\ln 0.5}{\ln 0.98} \approx 34.3$ days.
- **Effective window:** $\sum_{t\ge0}\gamma^t = \dfrac{1}{1-\gamma} = 50$ days.

This lets the model follow routine changes over a semester, like exam weeks or a new timetable.

---

## 6. The model: Bayesian linear regression

### 6.1 Likelihood

The scaled reward is modelled as linear in the features plus Gaussian noise:

$$
y_i = \varphi_i^\top \theta + \varepsilon_i, \qquad \varepsilon_i \sim \mathcal{N}\!\left(0,\ \frac{\sigma^2}{w_i}\right)
$$

A weight $w_i$ is equivalent to dividing the noise variance by $w_i$: a down-weighted row is treated as *noisier*, so it moves the estimate less. $\sigma^2 = 0.25$ because the four reward levels $\{1, 0.5, -0.25, -0.5\}$ have a variance of roughly 0.3 for a typical user. One row is noisy evidence, not a verdict.

### 6.2 Prior

$$
\theta \sim \mathcal{N}\!\left(\mathbf{0},\ \Lambda_0^{-1}\right), \qquad
\Lambda_0 = \operatorname{diag}\Big(\underbrace{\tfrac{1}{s_c^2},\dots}_{9 \times 1.0},\ \underbrace{\tfrac{1}{s_h^2},\dots}_{8 \times 16}\Big)
$$

- **Context weights get a wide prior** ($s_c = 1$, precision 1). They can easily absorb base rates.
- **Hour weights get a narrow prior** ($s_h = 0.25$, precision 16). Time of day is assumed to be a **modest correction** until the data says otherwise.
- **The prior mean is $\mathbf 0$.** With no data the model has no opinion, which is exactly the pre-RL scheduler.

### 6.3 Posterior (derivation)

By Bayes' rule, $p(\theta \mid \text{data}) \propto p(\text{data} \mid \theta)\,p(\theta)$. Taking logs and dropping constants:

$$
\log p(\theta \mid \text{data})
= -\frac{1}{2\sigma^2}\sum_i w_i\,(y_i - \varphi_i^\top\theta)^2 \;-\; \frac12\,\theta^\top\Lambda_0\,\theta \;+\; \text{const}
$$

Expand the square, $(y_i - \varphi_i^\top\theta)^2 = y_i^2 - 2y_i\varphi_i^\top\theta + \theta^\top\varphi_i\varphi_i^\top\theta$, and collect the terms in $\theta$:

$$
= -\frac12\,\theta^\top\underbrace{\Big(\Lambda_0 + \frac{1}{\sigma^2}\sum_i w_i\,\varphi_i\varphi_i^\top\Big)}_{\Lambda}\theta
\;+\; \theta^\top \underbrace{\Big(\frac{1}{\sigma^2}\sum_i w_i\,y_i\,\varphi_i\Big)}_{\mathbf b}
\;+\; \text{const}
$$

A quadratic form $-\tfrac12\theta^\top\Lambda\theta + \theta^\top\mathbf b$ is the log-density of a Gaussian. Completing the square:

$$
-\tfrac12(\theta - \Lambda^{-1}\mathbf b)^\top\Lambda(\theta - \Lambda^{-1}\mathbf b) + \text{const}
$$

so the posterior is Gaussian:

$$
\boxed{\;
\theta \mid \text{data} \sim \mathcal{N}\!\left(\boldsymbol\mu,\ \Lambda^{-1}\right),\qquad
\Lambda = \Lambda_0 + \frac{1}{\sigma^2}\sum_i w_i\,\varphi_i\varphi_i^\top,\qquad
\boldsymbol\mu = \Lambda^{-1}\mathbf b
\;}
$$

This is **conjugacy**: a Gaussian prior with a Gaussian likelihood gives a Gaussian posterior in closed form, with no iterative training.

**In code** (`fit_posterior`), each observation is one weighted rank-1 update:

```python
precision = np.diag(1.0 / PRIOR_VAR)                          # Λ0
for obs, weight in weight_observations(observations):
    w   = weight * discount ** age_days                        # w_i
    phi = features(...)                                        # φ_i
    precision += (w / NOISE_VAR) * np.outer(phi, phi)          # Λ += (w/σ²) φφᵀ
    b         += (w / NOISE_VAR) * phi * (obs.reward / 20)     # b += (w/σ²) φ y
mean = np.linalg.solve(precision, b)                           # μ = Λ⁻¹ b
```

It also reports $n_{\text{eff}} = \sum_i w_i$, the effective number of observations after weighting.

### 6.4 Equivalent view: weighted ridge regression

The posterior mean $\boldsymbol\mu$ is also the minimiser of

$$
\sum_i w_i\,(y_i - \varphi_i^\top\theta)^2 \;+\; \sigma^2\,\theta^\top\Lambda_0\,\theta
$$

so it's ridge regression with a **different penalty per block**: $\lambda_{\text{ctx}} = \sigma^2/s_c^2 = 0.25$ and $\lambda_{\text{hour}} = \sigma^2/s_h^2 = 4$. Hour weights are penalised 16× harder, which is why the hour curve moves slowly and the context terms absorb most of the early signal (see §7).

The model is **refit from scratch on every scheduler run**. With a few hundred rows and $D = 17$ it takes milliseconds, and there's no stored model to go stale.

---

## 7. Worked example A: one observation, by hand

The scheduler suggested **18:00 on a Tuesday** for a **medium-energy admin** task; the user completed it there ($r = +20 \Rightarrow y = 1$). Age 0, so $w = 1$.

**Feature vector.** Tuesday is not a weekend and medium energy gives $\tilde e = 0$, so

- context: intercept $= 1$, admin $= 1$, everything else $0$
- $\mathbf g(18) = [\sin(3\pi/2),\ \cos(3\pi/2),\ \sin(3\pi),\ \cos(3\pi)] = [-1,\ 0,\ 0,\ -1]$
- $\tilde e\,\mathbf g(18) = \mathbf 0$

**One observation, closed form.** For a single row, the posterior update reduces, via the Sherman–Morrison identity, to

$$
\boldsymbol\mu = \frac{\Lambda_0^{-1}\varphi\; y}{\sigma^2 + \varphi^\top\Lambda_0^{-1}\varphi}
$$

The prior variance of the prediction is

$$
\varphi^\top\Lambda_0^{-1}\varphi = \underbrace{1\cdot1}_{\text{intercept}} + \underbrace{1\cdot1}_{\text{admin}} + \underbrace{0.0625\cdot(1+1)}_{\text{hour terms}} = 2.125,
\qquad \text{denominator} = 0.25 + 2.125 = 2.375
$$

So:

- **intercept and admin weights:** $\mu = 1 \cdot 1 / 2.375 = \mathbf{0.421}$ each
- **hour weights:** $\mu = 0.0625 \cdot (-1)/2.375 = \mathbf{-0.0263}$ on the $\sin(2\pi h/24)$ and $\cos(4\pi h/24)$ terms

**Resulting bias at 18:00:**

$$
b(18) = \mathbf g(18)^\top\boldsymbol\alpha = (-1)(-0.0263) + (-1)(-0.0263) = \mathbf{0.053}
$$

Running the code gives exactly this: `mu context = [0.421, 0, 0, 0.421, ...]`, `mu hour = [-0.026, 0, 0, -0.026, ...]`, and bias 0.053 at 18:00, 0.048 at 17:00 and 19:00, −0.026 at 12:00.

> **Key insight:** one success mostly teaches *"this user completes admin tasks"*. That goes into the context terms (0.421), not *"18:00 is good"* (only 0.053). The hour curve learns from **contrasts between hours**: successes at some hours and failures at others. That's the control-variable design from §4.1 at work.

---

## 8. Thompson sampling

### 8.1 Why not just use the mean $\boldsymbol\mu$?

If the scheduler always used $\boldsymbol\mu$, it would keep suggesting the hours that currently look best and **never collect evidence** about the others. This is the exploration–exploitation dilemma of a **contextual bandit**: each "arm" is an hour, and each pull is a slot suggestion.

**Thompson sampling** resolves it: at decision time, draw one plausible parameter vector from the posterior and act as if it were true:

$$
\tilde\theta \sim \mathcal{N}\!\left(\boldsymbol\mu,\ \Lambda^{-1}\right)
$$

- **Uncertain hours** have wide posteriors, so they sometimes get a high draw and get tried (**exploration**).
- **Well-evidenced hours** have narrow posteriors, so their draws stay close to the mean (**exploitation**).
- An hour gets favoured with probability roughly equal to the posterior probability that it really *is* good (**probability matching**). Exploration fades automatically as $\Lambda$ grows with data, with no tuning schedule.

### 8.2 How the draw is computed: `Posterior.sample`

The code samples using the **precision** matrix directly, without inverting it. Factor $\Lambda = LL^\top$ (Cholesky, $L$ lower-triangular), draw $\mathbf z \sim \mathcal N(\mathbf 0, I)$, and set

$$
\tilde\theta = \boldsymbol\mu + L^{-\top}\mathbf z
$$

**Proof that this has the right distribution.** $L^{-\top}\mathbf z$ is a linear map of a standard normal, so it's Gaussian with mean $\mathbf 0$ and covariance

$$
\operatorname{Cov}(L^{-\top}\mathbf z) = L^{-\top}\,I\,L^{-1} = (LL^\top)^{-1} = \Lambda^{-1}. \qquad\blacksquare
$$

```python
chol = np.linalg.cholesky(self.precision)        # Λ = L Lᵀ
z    = rng.standard_normal(len(self.mean))       # z ~ N(0, I)
return self.mean + np.linalg.solve(chol.T, z)    # μ + L⁻ᵀ z
```

`solve(chol.T, z)` computes $L^{-\top}\mathbf z$ by back-substitution, which is cheaper and numerically safer than forming $\Lambda^{-1}$. Empirical check: over 20,000 draws, the sample covariance matched $\Lambda^{-1}$ to within 0.015.

### 8.3 One draw per scheduler run

`sample_slot_policy` draws **once per run** and wraps it in a `SlotPolicy`. Every task in that plan is scored under the same hypothesis about the user, so the plan is internally consistent: 09:00 can't be judged good for one task and bad for the next by two contradictory draws. Different tasks still get different curves, because their energy $\tilde e$ differs (§9).

---

## 9. From $\tilde\theta$ to the `rl_bias` curve

`SlotPolicy.bias(energy)` keeps only the hour block $[\tilde{\boldsymbol\alpha}\,|\,\tilde{\boldsymbol\beta}]$ and evaluates it at each hour $h = 0,\dots,23$:

$$
\boxed{\;
b(h) = \operatorname{clip}_{[-1,\,1]}\!\Big(\kappa\,\big[\,\mathbf g(h)^\top\tilde{\boldsymbol\alpha} \;+\; \tilde e\;\mathbf g(h)^\top\tilde{\boldsymbol\beta}\,\big]\Big)
= \operatorname{clip}_{[-1,\,1]}\!\Big(\kappa\,\mathbf g(h)^\top\big(\tilde{\boldsymbol\alpha} + \tilde e\,\tilde{\boldsymbol\beta}\big)\Big)
\;}
$$

rounded to 4 decimals.

- **The context terms are left out of $b(h)$.** They shift every hour of a task equally, so they say nothing about *when*. Inside CP-SAT, a constant shift would only change which *task* gets dropped when the calendar is full, which is out of scope.
- **Energy changes the curve's shape.** The effective hour weights are $\tilde{\boldsymbol\alpha} + \tilde e\,\tilde{\boldsymbol\beta}$. For a **medium** task ($\tilde e = 0$) the curve is just $\mathbf g(h)^\top\tilde{\boldsymbol\alpha}$. That's the curve the Pipeline tab plots, via `/schedule/cpsat/energy-curve`. A peak task ($\tilde e = 1$) uses $\tilde{\boldsymbol\alpha} + \tilde{\boldsymbol\beta}$; a very-low one ($\tilde e = -1$) uses $\tilde{\boldsymbol\alpha} - \tilde{\boldsymbol\beta}$.
- **$\kappa$ (`RL_KAPPA`) scales the learned term.** $\kappa = 0$ returns `ZERO_POLICY`: all zeros, i.e. the pre-RL scheduler.
- **The clip keeps $b(h)$ in $[-1, 1]$,** the range `compute_slot_scores` is built around.

### 9.1 Uncertainty of the curve at each hour

Write $\boldsymbol\psi(h) = [\mathbf g(h)\,;\ \tilde e\,\mathbf g(h)] \in \mathbb R^8$ and let $\Sigma_{hh}$ be the hour block of $\Lambda^{-1}$. Ignoring the clip, the bias at hour $h$ across Thompson draws is distributed as

$$
b(h) \sim \mathcal N\!\Big(\kappa\,\boldsymbol\psi(h)^\top\boldsymbol\mu_{\text{hour}},\ \ \kappa^2\,\boldsymbol\psi(h)^\top\Sigma_{hh}\,\boldsymbol\psi(h)\Big)
$$

**Cold start (no data).** $\Sigma_{hh} = s_h^2 I = 0.0625\,I$, so

$$
\operatorname{Var}[b(h)] = 0.0625\,\big(\|\mathbf g(h)\|^2 + \tilde e^2\|\mathbf g(h)\|^2\big) = 0.0625\cdot 2\,(1 + \tilde e^2)
$$

| Task energy | $\tilde e$ | std of $b(h)$ with no data |
|---|---|---|
| medium | 0 | $\sqrt{0.125} = \mathbf{0.354}$ |
| low / high | ±0.5 | $\sqrt{0.156} = 0.395$ |
| very_low / peak | ±1 | $\sqrt{0.25} = \mathbf{0.5}$ |

Verified by the code: prior std is 0.354 at every hour for medium and 0.5 for peak. So **with zero data the curve is not flat.** It's a random smooth wave of typical size ±0.35. Across a day, the most-moved hour usually lands around ±0.55 (±0.75 for very_low/peak). That's the cold-start exploration, and it's what the Pipeline tab currently shows, since no rows have been rewarded.

---

## 10. Worked example B: ten observations

Simulated history for a medium-energy admin user, with ages spread over the last 2–3 weeks:
- 6 completions with the slot kept (+20) at 18:00 / 19:00
- 4 abandonments with the slot kept (−5) at 09:00

Result: $n_{\text{eff}} = 8.74$, below 10 because of decay.

**Posterior mean ± std of $b(h)$** (medium energy, from the code):

| Hour | 06 | 09 | 12 | 15 | 17 | **18** | 19 | 21 | 00 |
|---|---|---|---|---|---|---|---|---|---|
| mean | −0.14 | **−0.45** | −0.33 | +0.23 | +0.47 | **+0.48** | +0.43 | +0.21 | −0.02 |
| std | 0.35 | 0.26 | 0.31 | 0.32 | 0.25 | 0.25 | 0.27 | 0.33 | 0.35 |

What the table shows:
- **The curve learned the contrast:** a peak around 17–19, a trough at 9.
- **Smoothness:** 17:00 and 21:00 were never observed, but they inherit from 18–19.
- **Uncertainty shrinks where there's evidence:** 0.25 at 9 and 18, against 0.35 at 06 and 00, which were never observed and remain at the prior std.

**Three Thompson draws** from that posterior, i.e. three scheduler runs:

| Hour | 06 | 09 | 12 | 15 | 17 | 18 | 19 | 21 | 00 |
|---|---|---|---|---|---|---|---|---|---|
| draw 0 | −0.21 | −0.65 | −0.41 | +0.28 | +0.51 | +0.51 | +0.44 | +0.23 | +0.11 |
| draw 1 | −0.61 | −0.67 | −0.18 | +0.62 | +0.90 | +0.90 | +0.81 | +0.44 | −0.12 |
| draw 2 | −0.37 | −0.40 | −0.49 | −0.33 | +0.07 | +0.32 | +0.55 | **+0.82** | +0.54 |

Draws 0 and 1 exploit the evening peak. Draw 2 **explores**: it pushes the peak to 21:00 and lifts midnight, hours with little evidence. If the user completes something at 21:00 in that run, the model learns it; if not, that hypothesis loses probability.

---

## 11. Worked example C: one task placed between fixed classes (11:25–13:15, +20)

**Scenario.** A Wednesday (illustrative) with two fixed commitments. CP-SAT places a new task (admin, medium energy, 110 min, as one chunk) in the gap between them, and the user completes it there:

```
08:50 ███ class ███ 11:20   11:25 ▓▓▓▓▓▓ NEW TASK (CP-SAT) ▓▓▓▓▓▓ 13:15   13:20 ███ lab ███ 15:00
```

All numbers below come from running `ml/slot_bandit.py` on this exact observation.

### 11.1 Stage by stage

**① Scheduling run.** The fixed commitments are **blocked time** for CP-SAT. They narrow the free windows, but they **never enter the bandit**. CP-SAT chooses 11:25 from the hour scores of §12; at this point the user has no rewarded rows, so that run's `rl_bias` was a cold-start draw (§9.1). `save_assignments` then writes one row to `slot_preference_feedback`:

| field | value | note |
|---|---|---|
| `hour_of_day` | **11** | `assignment.start.hour`: only the **start hour**. The `:25` is dropped, and so are the 12:00 and 13:00 hours the task also covered. |
| `day_of_week` | 2 (Wed) | not a weekend → $w(d) = 0$ |
| `was_kept` | true | the user didn't move it |
| `reward` | NULL | not judged yet |

**② User ticks "done".** The task becomes `completed`; the feedback row is untouched.

**③ Reward job.** `update_rl_rewards` sees completed + kept → $r = +20$, so $y = r/20 = 1$.

**④ Next scheduler run.** The row becomes an `Observation(hour=11, weekday=2, category="admin", energy=0.6, reward=+20)`. It is the task's latest run and a single chunk, so $u = 1$. If the next run is the same day, $w = 1$; a day later, $w = 0.98$, which changes the results below only in the 4th decimal.

### 11.2 The feature vector

$$
\mathbf g(11) = \Big[\sin\tfrac{11\pi}{12},\ \cos\tfrac{11\pi}{12},\ \sin\tfrac{11\pi}{6},\ \cos\tfrac{11\pi}{6}\Big] = [\,0.2588,\ -0.9659,\ -0.5,\ 0.8660\,]
$$

- context: intercept $= 1$, admin $= 1$, weekend $= 0$, $\tilde e = 0$
- hour: $\mathbf g(11)$ as above; the interaction half is $\tilde e\,\mathbf g(11) = \mathbf 0$

### 11.3 The posterior update

Exactly as in §7, the single-row update gives

$$
\varphi^\top\Lambda_0^{-1}\varphi = 1 + 1 + 0.0625\,\|\mathbf g(11)\|^2 = 2.125, \qquad \sigma^2 + 2.125 = 2.375
$$

This denominator is the same for **any** single weekday, medium-energy observation, whatever its hour, because $\|\mathbf g(h)\|^2 = 2$ always. The mean becomes:

- **context:** intercept and admin each get $1/2.375 = \mathbf{0.421}$, so most of the +20 is read as *"this user completes admin tasks"*
- **hour weights:** $\boldsymbol\alpha = \dfrac{0.0625}{2.375}\,\mathbf g(11) = 0.0263\,\mathbf g(11) = [\,0.0068,\ -0.0254,\ -0.0132,\ 0.0228\,]$
- **interaction:** $\boldsymbol\beta$ stays $\mathbf 0$, since $\tilde e = 0$. So low- and high-energy tasks get exactly the same nudge as medium ones, because the effective weights $\boldsymbol\alpha + \tilde e\boldsymbol\beta = \boldsymbol\alpha$ for every $\tilde e$.

### 11.4 How the learned wave changes: a bump centred on 11:00

Plug $\boldsymbol\alpha$ into the bias formula of §9 and use $\sin a\sin b + \cos a\cos b = \cos(a-b)$:

$$
\bar b(h) = \mathbf g(h)^\top\boldsymbol\alpha = 0.0263\;\mathbf g(h)^\top\mathbf g(11)
= 0.0263\,\Big[\cos\tfrac{\pi(h-11)}{12} + \cos\tfrac{\pi(h-11)}{6}\Big]
$$

So one observation adds a fixed **"harmonic kernel"** $k(\Delta) = \cos\frac{\pi\Delta}{12} + \cos\frac{\pi\Delta}{6}$, centred on the observed hour, with $\Delta = h - 11$ and scaled by 0.0263. Its shape:

- **positive for $|\Delta| < 4$,** i.e. **07:00–15:00**, peaking at 11:00 with $k = 2$
- **zero at $\Delta = \pm4$ and $\Delta = 12$** (23:00)
- **slightly negative in between,** with the lowest point $k = -1.125$ at $\Delta \approx \pm7$ (≈04:00 and ≈18:00). The model expects the hours opposite the success to be a bit worse; that's the price of describing the day with only two harmonics.

**Mean and std of $b(h)$ after this one completion** (medium energy, from the code):

| Hour | 05 | 08 | 09 | 10 | **11** | 12 | 13 | 14 | 17 | 23 |
|---|---|---|---|---|---|---|---|---|---|---|
| $\Delta$ | −6 | −3 | −2 | −1 | 0 | +1 | +2 | +3 | +6 | +12 |
| mean (before: 0) | −0.026 | +0.019 | +0.036 | +0.048 | **+0.053** | +0.048 | +0.036 | +0.019 | −0.026 | 0.000 |
| std (before: 0.354) | 0.351 | 0.352 | 0.349 | 0.346 | **0.344** | 0.346 | 0.349 | 0.352 | 0.351 | 0.354 |

The curve is symmetric around 11:00. The task also ran through 12:00 and 13:00, but those hours only rise through smoothness; they weren't observed.

### 11.5 How the uncertainty changes

The posterior covariance only shrinks along the direction of this one observation. For each hour:

$$
\operatorname{Var}[b(h)] = 0.125 - \frac{\big(0.0625\;k(h-11)\big)^2}{2.375}
$$

It shrinks most at 11:00 ($k = 2$: $0.125 \to 0.1184$, std $0.354 \to 0.344$) and not at all at 23:00 ($k = 0$). Exploration therefore stays almost as strong as before: one data point barely narrows a 17-parameter belief.

### 11.6 What the next run's Thompson draw looks like

The same random vector $\mathbf z$ drawn from the prior (before) and from this posterior (after):

| Hour | 05 | 08 | 11 | 14 | 17 | 23 |
|---|---|---|---|---|---|---|
| draw before (prior) | +0.834 | +0.803 | +0.144 | −0.576 | −0.800 | −0.177 |
| draw after (posterior) | +0.806 | +0.822 | +0.198 | −0.556 | −0.827 | −0.178 |
| change | −0.03 | +0.02 | **+0.05** | +0.02 | −0.03 | 0.00 |

The **change** row is the learned bump from §11.4. Its size, about 0.05, is tiny next to the random exploration wave (±0.8 in this draw). So after one completion, where the next task lands is still mostly decided by exploration and the static terms.

### 11.7 Effect on the CP-SAT score

With 13.0 points per unit of bias (§12), the learned shift is worth $0.053 \times 13.0 \approx$ **+0.7 points** at 11:00 out of 100. Because scores are truncated to integers, that's 0 or 1 point.

### 11.8 What does *not* change

- **The static energy curve $E(h)$ (`DEFAULT_ENERGY`).** It is hardcoded: $E(11) = 0.9$ before and after. For a medium task, energy match at 11:00 stays $1 - |0.9 - 0.6| = 0.70$. Only the **learned** `rl_bias` wave moves.
- **The fixed commitments.** They only constrain where CP-SAT can place tasks.
- **The completion and procrastination models (XGBoost/LightGBM).** They retrain weekly, are global rather than per-user, and are separate from the bandit.
- **The end time, the minutes, and the other hours covered.** Only `start.hour = 11` is recorded.

### 11.9 Variants

**Split into two chunks** (e.g. starting 11:25 and 12:20). The run writes two rows, hours 11 and 12, each with weight $u = \tfrac12$. The bump's centre moves to 11:30:

| Hour | 09 | 10 | 11 | 12 | 13 | 14 |
|---|---|---|---|---|---|---|
| mean $b(h)$ | +0.027 | +0.042 | **+0.051** | **+0.051** | +0.042 | +0.027 |

**The same success repeated, always at 11:00.** With $N$ identical rows, the update is still rank-1:

$$
\bar b(11) = \frac{0.0625 \cdot 2 \cdot N}{0.25 + 2.125\,N} \;\xrightarrow{N\to\infty}\; \frac{0.125}{2.125} = \mathbf{0.0588}
$$

| $N$ completions at 11:00 | 1 | 5 | 20 | 200 |
|---|---|---|---|---|
| $\bar b(11)$ | 0.0526 | 0.0575 | 0.0585 | 0.0588 |

It **saturates at about 0.06**. If every success happens at the same hour, the model can't tell *"11:00 is good"* apart from *"this user completes admin tasks"*. So it gives the hour only its prior share of the credit, $0.125/2.125 \approx 6\%$, and puts the rest in the context terms. The hour curve only grows when there's **contrast**: outcomes at different hours, like the abandonments at 09:00 in Example B (§10), which produced a ±0.45 swing.

---

## 12. How `rl_bias` enters the CP-SAT score

In `compute_slot_scores` (services/cpsat_bridge.py), each hour's raw score is a weighted blend:

$$
s(h) = 0.35\,\underbrace{\big(1 - |E(h) - e|\big)}_{\text{energy match}} + 0.30\,\underbrace{p}_{\text{completion prob}} + 0.20\,\underbrace{(1-q)}_{\text{1 − procrastination risk}} + 0.15\,\underbrace{b(h)}_{\text{rl\_bias}}
$$

where $E(h)$ is the static `DEFAULT_ENERGY` curve. The first three terms lie in $[0,1]$ but $b(h) \in [-1,1]$, so $s(h) \in [-0.15,\ 1.00]$. CP-SAT's quality variable has lower bound 0, so a negative score would make that hour *infeasible*, not just worse. The score is therefore **affinely remapped**, not clipped:

$$
\text{score}(h) = \left\lfloor 100\cdot\frac{s(h) + 0.15}{1.15} \right\rfloor \in [0, 100]
$$

Each unit of bias is worth

$$
\frac{\partial\,\text{score}}{\partial\,b} = \frac{100 \times 0.15}{1.15} \approx \mathbf{13.0 \text{ points}}
$$

So the cold-start wiggle (±0.35) moves an hour by about **±4.6 points**. The learned peak in example B (+0.48) adds about **+6.3 points** at 18:00, and the trough (−0.45) costs about **−5.9 points** at 09:00. That's a nudge, not an override: energy match and the ML models still dominate.

---

## 13. Code map

| Maths | Function / constant |
|---|---|
| $\mathbf g(h)$ | `_harmonics(hour)` |
| $\tilde e$ | `_scaled_energy(energy)` |
| $[\mathbf g(h);\ \tilde e\,\mathbf g(h)]$ | `_hour_terms(hour, energy)` |
| $\varphi(h,d,c,e)$ | `features(...)` |
| $\Lambda_0$ | `np.diag(1.0 / PRIOR_VAR)` |
| latest run only, $u_i = 1/k_i$ | `weight_observations(...)` |
| $w_i = u_i\gamma^{a_i}$, $\Lambda$, $\mathbf b$, $\boldsymbol\mu$ | `fit_posterior(...)` |
| $\tilde\theta = \boldsymbol\mu + L^{-\top}\mathbf z$ | `Posterior.sample(rng)` |
| $b(h)$ | `SlotPolicy.bias(energy)` |
| $\kappa = 0$ kill switch | `ZERO_POLICY`, `RL_KAPPA` |
| load rows, fit, draw once per run | `services/cpsat_bridge.py`: `load_slot_observations`, `sample_slot_policy` |
| blend into score | `services/cpsat_bridge.py`: `compute_slot_scores` |

---

## 14. Practical notes and limits

- **No reward means no learning.** Only rows with a non-NULL `reward` reach the model, and rewards come from the `update_rl_rewards` Celery job. With Celery off, the posterior *is* the prior, and every curve is cold-start exploration (§9.1).
- **Only scheduler-placed tasks teach it.** Fixed-time tasks booked by the user have no feedback row, by design: the bandit judges the scheduler's choices.
- **Rough data needs:** about ten resolved tasks outweigh the prior on the main curve $\boldsymbol\alpha$. The energy interaction $\boldsymbol\beta$ needs more, because only tasks away from medium energy ($\tilde e \ne 0$) inform it.
- **The constants are starting values, not tuned:** $s_c, s_h, \sigma^2, \gamma$ are educated guesses. `docs/RL_INTEGRATION_PLAN.md` describes the evaluation meant to tune them.
- **The testing clock affects decay.** $a_i$ is measured from the app's "now", so jumping the fake clock forward ages all evidence.
- **Failure is safe.** If the fit throws, `sample_slot_policy` logs it and returns `ZERO_POLICY`, so planning never breaks because of RL.
