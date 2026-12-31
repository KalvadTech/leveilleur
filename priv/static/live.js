import { connect } from '/assets/arizona.min.js';

const banner = document.createElement('div');
banner.id = 'live-error';
banner.className = 'live-error';
banner.hidden = true;
banner.setAttribute('role', 'alert');
banner.setAttribute('aria-live', 'assertive');

const message = document.createElement('span');
message.className = 'live-error-message';
banner.appendChild(message);

const reload = document.createElement('button');
reload.type = 'button';
reload.className = 'button secondary';
reload.textContent = 'Reload';
reload.addEventListener('click', () => location.reload());
banner.appendChild(reload);

const dismiss = document.createElement('button');
dismiss.type = 'button';
dismiss.className = 'link-button';
dismiss.textContent = 'Dismiss';
dismiss.addEventListener('click', () => {
  banner.hidden = true;
});
banner.appendChild(dismiss);
document.body.appendChild(banner);

function showError(text) {
  message.textContent = text;
  banner.hidden = false;
}

document.addEventListener('arizona:disconnected', (event) => {
  const code = event.detail?.code;
  if (code === 4500 || code === 4501) {
    showError(`The live view failed (Arizona error ${code}). Reload the page. If it fails again, check the server logs.`);
  } else if (code !== 1000 && code !== 4502) {
    showError(`The live connection was lost (code ${code}). Arizona is reconnecting.`);
  }
});

document.addEventListener('arizona:connected', () => {
  banner.hidden = true;
});

window.addEventListener('error', (event) => {
  showError(`A browser error occurred: ${event.message}`);
});

window.addEventListener('unhandledrejection', () => {
  showError('A browser request failed. Check the console and server logs.');
});

connect('/ws');
