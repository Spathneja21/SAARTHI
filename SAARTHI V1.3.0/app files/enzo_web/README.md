# Enzo for the web

Enzo, Saarthi's avatar, as a drop-in web component. It's a single file, `enzo.js`, with no dependencies and no build step. It works in plain HTML, React, Vue or anything else that renders HTML.

It's a port of the app's own avatar (`lib/features/avatar/saarthi_avatar.dart`), so it looks and moves the same: the same 21 moods, the 3D head turning, blinking, looking around, emotes and gestures.

Open `index.html` in a browser to try every mood and action.

## Quick start

```html
<script src="enzo.js"></script>

<enzo-avatar mood="happy" size="240" follow-cursor></enzo-avatar>
```

The script registers the `<enzo-avatar>` tag, so load it once, anywhere on the page (a `defer` script tag works too).

## Attributes

| Attribute | What it does |
|---|---|
| `mood` | One of the moods below. Default `idle`. |
| `size` | Width in px. The height follows (about 0.79 × width). You can also set `width` in CSS, for example `width: 100%`. |
| `follow-cursor` | His eyes and head follow the mouse around the page. |
| `no-poke` | Clicking him does nothing. By default a click plays a playful reaction. |
| `still` | A still Enzo: no blinking, bobbing or looking around. It also switches on automatically for visitors with "reduce motion" turned on. |
| `label` | Screen-reader label. Default "Enzo". |
| `head-color`, `frame-color`, `screen-color`, `eye-color`, `blush-color` | Colours as hex (`#FF8032`). The defaults are the team's design: head `#FF8032`, frame `#FEFEFE`, screen `#000000`, eyes `#5CE1E6`, blush `#FF7AA8`. |

## Moods

| Mood | Look |
|---|---|
| `idle` | Breathing, blinking, looking around. After about 45 s he daydreams for a bit. |
| `listening` | Eyes wide, the screen glowing. |
| `thinking` | Looking up and aside, with three dots. |
| `talking` | A pixel mouth moving. |
| `happy` | "∩" eyes and a small hop. |
| `joy` | Big "∩" eyes, blush and twinkles. |
| `celebrate` | Joy, with a big hop and sparkles around his head. |
| `serious` | Flat brows, steady. |
| `surprised` | Big eyes, a round mouth, a jolt. |
| `sad` | Low eyes, a frown, a tear now and then. |
| `love` | Pulsing heart eyes. |
| `curious` | One eye bigger under a raised brow. |
| `concerned` | Small, worried eyes. |
| `sleepy` | Flat eyes, a dimmed screen, drifting "z"s. |
| `starry` | Twinkling star eyes and a double hop. |
| `cheerful` | "^ ^" eyes and a bounce. |
| `wink` | One eye shut in a "<". |
| `laughing` | "> <" eyes, shaking. |
| `shy` | Soft "⌒" eyes, blush, looking away. |
| `content` | Soft "⌒" eyes, a slow sway. |
| `dreamy` | Closed eyes, bubbles rising. |

## JavaScript

```js
const enzo = document.querySelector('enzo-avatar');

enzo.mood = 'celebrate';          // stays until changed
await enzo.react('joy', 1800);    // shows joy for 1.8 s, then back to the previous mood
enzo.poke();                      // what a click does: a different playful look each time

enzo.nod();                       // two quick nods
enzo.shake();                     // a short head shake
enzo.emote('heart', 1500);        // a pixel picture on the screen: check, exclaim, question, heart, sleep
enzo.powerOn();                   // old-TV switch-on effect
enzo.glitch();                    // a burst of static

enzo.gaze = { x: 1, y: 0.5 };     // look somewhere (-1…1 on each axis); null to look around again
enzo.progress = 0.6;              // a pixel progress bar; -1 for "working on it"; null hides it
enzo.level = 0.8;                 // voice level 0–1 while listening or talking; null animates on its own

customElements.get('enzo-avatar').moods;   // the list of all moods
enzo.addEventListener('enzo-poke', () => { /* he was clicked */ });
```

## In React

```jsx
// Load enzo.js once (e.g. <script src="/enzo.js" defer> in index.html, or import './enzo.js').
export function Hero() {
  const ref = useRef(null);
  return (
    <enzo-avatar
      ref={ref}
      mood="happy"
      size="280"
      follow-cursor=""
      onClick={() => ref.current?.react('celebrate')}
    />
  );
}
```

## Ideas for the download page

- **Hero:** `<enzo-avatar mood="happy" size="280" follow-cursor>`. When the visitor arrives he says hi: `enzo.powerOn(); enzo.react('joy')`.
- **Download button:** on hover, `enzo.mood = 'starry'`; on click, `enzo.react('celebrate', 2200)`.
- **Small Enzos** next to each feature, with different moods (`thinking` next to the planner, `sleepy` next to sleep, `celebrate` next to streaks). Add `no-poke` if they shouldn't react to clicks.

## Notes

- **Performance:** each Enzo animates only while it's on screen and the tab is visible. Twenty on one page (as in the demo) runs smoothly.
- **Browsers:** current Chrome, Edge, Safari and Firefox (it uses CSS 3D transforms and canvas).
- **Single source of truth:** the app's Dart file is the original. If Enzo changes in the app (new moods, new colours), ask Shabd for an updated `enzo.js` rather than editing this one by hand.
