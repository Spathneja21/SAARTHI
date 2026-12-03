# Saarthi on Firebase Hosting

This folder holds the reset page that the password-reset email opens (`/auth/action`). It's hosted free on Firebase Hosting at **https://saarthi-931dd.web.app**, so it works whether or not the AWS box is running.

| File | What it is |
|---|---|
| `public/auth/action.html`, `.css`, `.js` | Firebase's email-action handler: password reset, plus email verification and recovery, which use the same link. It uses Saarthi's colours and fonts, with Enzo reacting. |
| `public/enzo.js` | A copy of `../enzo_web/enzo.js`. Re-copy it when Enzo changes. |
| `public/fonts/` | Bricolage Grotesque and Geist, from `../assets/fonts/` (SIL OFL licence). |
| `public/index.html` | A small landing page for the site root. |
| `firebase.json` | Clean URLs plus security headers. The reset page gets no caching, no referrer, no framing and a strict Content-Security-Policy. |

## How a reset works
1. In the app, tap **Forgot password?**. Firebase emails a link to `https://saarthi-931dd.web.app/auth/action?mode=resetPassword&oobCode=…`.
2. **On a phone**, the page offers **Open Saarthi**. That hands the code to the app as `saarthi://reset-password?oobCode=…`, and the app's `ResetPasswordScreen` sets the password and signs you straight in. There's also **Or set it here**.
3. **On a computer**, the page shows the form directly. After saving, a phone gets an **Open Saarthi** button (`saarthi://login?email=…`) that opens the sign-in screen with the email filled in.

## Deploy
Do the one-time setup first; it's your Google account, so it opens a browser:
```sh
npx firebase-tools login
```
Then deploy, every time something here changes:
```sh
cd saarthi/hosting
npx firebase-tools deploy --only hosting
```
If it says the Hosting site doesn't exist yet, open Firebase Console → Hosting → **Get started** once (skip the steps it shows), then deploy again.

## Firebase Console settings (one time)
**Project settings → General**
- Public-facing name: `Saarthi`
- Support email: `saarthi.team01@gmail.com`

**Authentication → Templates → Password reset** (pencil icon)
- Sender name: `Saarthi`
- Reply to: `saarthi.team01@gmail.com`
- Subject: `Reset your Saarthi password`
- Message:
  ```html
  <p>Hi,</p>
  <p>Someone asked to reset the password for your Saarthi account, %EMAIL%.</p>
  <p><a href="%LINK%">Choose a new password</a></p>
  <p>The link works once and expires in an hour. If you didn't ask for this, you can ignore this email; your password stays the same.</p>
  <p>Enzo and the Saarthi team</p>
  ```
- **Customize action URL** (link at the bottom of the template): `https://saarthi-931dd.web.app/auth/action`. This one setting applies to every email template.

**Authentication → Templates → SMTP settings** (sends through Gmail, so the emails reach the inbox)
1. On the `saarthi.team01@gmail.com` Google account, turn on **2-Step Verification**. Then open https://myaccount.google.com/apppasswords and create an app password named "Firebase". It's 16 letters.
2. In Firebase, enable SMTP and fill in:
   - Sender address: `saarthi.team01@gmail.com`
   - SMTP server host: `smtp.gmail.com`
   - Port: `587`
   - Username: `saarthi.team01@gmail.com`
   - Password: the 16-letter app password
   - Security mode: `STARTTLS`

Gmail allows about 500 emails a day, which is plenty for now. Keep the app password out of git and out of chat.

## Testing
- **Locally:** serve `public/` with any static server (`python3 -m http.server`) and open `/auth/action?mode=resetPassword&oobCode=x`. It should say "This link didn't work".
- **In the app:**
  - simulator: `xcrun simctl openurl booted "saarthi://reset-password?oobCode=x"`
  - Android: `adb shell am start -a android.intent.action.VIEW -d "saarthi://reset-password?oobCode=x"`
  - Both should show the in-app "This link didn't work" screen.
- **For real:** use **Forgot password?** in the app with your own email.
