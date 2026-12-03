// Firebase's email-action handler for Saarthi: password reset (plus email
// verification and email recovery, which share the same action URL).
// See https://firebase.google.com/docs/auth/custom-email-handler
import { initializeApp } from 'https://www.gstatic.com/firebasejs/12.10.0/firebase-app.js';
import {
  getAuth,
  verifyPasswordResetCode,
  confirmPasswordReset,
  applyActionCode,
  checkActionCode,
} from 'https://www.gstatic.com/firebasejs/12.10.0/firebase-auth.js';

// The web app's public config (from lib/firebase_options.dart).
const app = initializeApp({
  apiKey: 'AIzaSyDjl1LNTlTYdpGOdTLRX2HvX9lPC-0rcYM',
  appId: '1:267790944430:web:7a9573c1eb4703dc9a453f',
  messagingSenderId: '267790944430',
  projectId: 'saarthi-931dd',
  authDomain: 'saarthi-931dd.firebaseapp.com',
});
const auth = getAuth(app);

const params = new URLSearchParams(location.search);
const mode = params.get('mode');
const code = params.get('oobCode');
// The code is a one-time key: keep it out of the address bar, history and
// anything that might copy the URL.
history.replaceState(null, '', location.pathname);

const isPhone =
  /Android|iPhone|iPad|iPod/i.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

const $ = (sel) => document.querySelector(sel);
const $$ = (sel) => document.querySelectorAll(sel);
const enzo = $('#enzo');

function show(view, mood) {
  for (const s of $$('[data-view]')) s.hidden = s.dataset.view !== view;
  if (mood) enzo.mood = mood;
}

function fill(slot, text) {
  for (const el of $$(`[data-slot="${slot}"]`)) el.textContent = text;
}

function appLink(path, query) {
  const q = new URLSearchParams(query).toString();
  return `saarthi://${path}${q ? `?${q}` : ''}`;
}

const MESSAGES = {
  'auth/expired-action-code': 'This link has expired. Ask for a new one from Saarthi: tap "Forgot password?" on the sign-in screen.',
  'auth/invalid-action-code': 'This link has already been used, or it isn\'t complete. Ask for a new one from Saarthi: tap "Forgot password?" on the sign-in screen.',
  'auth/user-disabled': 'This account has been disabled.',
  'auth/user-not-found': 'There is no Saarthi account for this link any more.',
  'auth/weak-password': 'That password is too weak. Use at least 6 characters.',
  'auth/network-request-failed': 'No connection. Check your internet and try again.',
  'auth/too-many-requests': 'Too many tries. Wait a moment and try again.',
};
const message = (e) => MESSAGES[e?.code] ?? 'Something went wrong. Please try again.';

function linkError(e) {
  fill('error', message(e));
  $('[data-slot="open-app"]').hidden = !isPhone;
  show('error', 'concerned');
}

// ── Password reset ──────────────────────────────────────────────────────

async function resetPassword() {
  let email;
  try {
    email = await verifyPasswordResetCode(auth, code);
  } catch (e) {
    linkError(e);
    return;
  }
  fill('email', email);
  $('[data-slot="email-field"]').value = email;

  // On a phone the app is most likely right there: hand it the code.
  if (isPhone) {
    $('[data-slot="open-reset"]').href = appLink('reset-password', { oobCode: code });
    show('choose', 'happy');
    $('[data-action="show-form"]').addEventListener('click', () => openForm());
  } else {
    openForm();
  }

  function openForm() {
    show('form', 'curious');
    $('#password').focus();
  }

  const password = $('#password'), confirm = $('#confirm');
  const error = $('[data-slot="form-error"]');
  const submit = $('form .button');

  // Enzo watches the form while it's filled in.
  for (const input of [password, confirm]) {
    input.addEventListener('focus', () => (enzo.gaze = { x: 0, y: 0.8 }));
    input.addEventListener('blur', () => (enzo.gaze = null));
  }
  $('[data-action="reveal"]').addEventListener('click', (ev) => {
    const hidden = password.type === 'password';
    password.type = confirm.type = hidden ? 'text' : 'password';
    ev.currentTarget.textContent = hidden ? 'Hide' : 'Show';
    ev.currentTarget.setAttribute('aria-label', hidden ? 'Hide password' : 'Show password');
  });

  $('form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const fail = (text) => {
      error.textContent = text;
      error.hidden = false;
      enzo.shake();
    };
    if (password.value.length < 6) return fail('Use at least 6 characters.');
    if (password.value !== confirm.value) return fail("The passwords don't match.");
    error.hidden = true;
    submit.disabled = true;
    enzo.mood = 'thinking';
    try {
      await confirmPasswordReset(auth, code, password.value);
    } catch (e) {
      submit.disabled = false;
      if (e?.code === 'auth/expired-action-code' || e?.code === 'auth/invalid-action-code') {
        linkError(e);
      } else {
        enzo.mood = 'sad';
        fail(message(e));
      }
      return;
    }
    password.value = confirm.value = '';
    if (isPhone) {
      const open = $('[data-slot="open-login"]');
      open.href = appLink('login', { email });
      open.hidden = false;
    }
    show('done', 'celebrate');
  });
}

// ── Email verification and recovery (same action URL) ───────────────────

async function verifyEmail() {
  try {
    await applyActionCode(auth, code);
    fill('done-title', 'Email verified');
    fill('done-body', 'Thanks! Your email address is confirmed.');
    show('done', 'joy');
  } catch (e) {
    linkError(e);
  }
}

async function recoverEmail() {
  try {
    const info = await checkActionCode(auth, code);
    await applyActionCode(auth, code);
    fill('done-title', 'Email restored');
    fill('done-body',
      `Your sign-in email is ${info.data.email} again. If you didn't ask for the change, reset your password from Saarthi's sign-in screen.`);
    show('done', 'content');
  } catch (e) {
    linkError(e);
  }
}

// ── Start ───────────────────────────────────────────────────────────────

if (!code) {
  linkError({ code: 'auth/invalid-action-code' });
} else if (mode === 'resetPassword') {
  resetPassword();
} else if (mode === 'verifyEmail') {
  verifyEmail();
} else if (mode === 'recoverEmail') {
  recoverEmail();
} else {
  linkError({ code: 'auth/invalid-action-code' });
}
