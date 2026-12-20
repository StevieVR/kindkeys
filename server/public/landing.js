// The landing page's top bar: clear at the very top, frosted once the page scrolls under it (landing.css: .nav.scrolled).
(() => {
  const nav = document.querySelector(".nav");
  if (!nav) return;
  const onScroll = () => nav.classList.toggle("scrolled", window.scrollY > 8);
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();
})();
