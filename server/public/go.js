// Runs first on the landing page, before it's drawn.
// The computer app shows the dashboard, never the landing page (older copies of it open the site's main address),
// and Google's sign-in answer belongs to the dashboard too (older links bring it here).
if (window.RETHINK_DESKTOP || location.hash.startsWith("#google&")) {
  location.replace("/dashboard" + location.search + location.hash);
}
// Signed in on this browser: the buttons say Open Dashboard instead of Sign In and Create Account.
try {
  if (localStorage.getItem("rethink.token")) document.documentElement.classList.add("is-signed-in");
} catch (e) { /* storage turned off: shown as signed out */ }
