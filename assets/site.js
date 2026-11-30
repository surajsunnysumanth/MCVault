/* One job: remember the appearance choice, and honour the system preference until there is one.
   No tracking, no network, nothing else. */
(function () {
  var root = document.documentElement;
  var stored = null;
  try { stored = localStorage.getItem("mcvault-theme"); } catch (e) {}
  if (stored === "light" || stored === "dark") root.setAttribute("data-theme", stored);

  function current() {
    var explicit = root.getAttribute("data-theme");
    if (explicit) return explicit;
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  function paint(button) {
    var next = current() === "dark" ? "light" : "dark";
    button.setAttribute("aria-label", next === "dark" ? "Switch to the dark appearance" : "Switch to the light appearance");
    button.setAttribute("title", button.getAttribute("aria-label"));
    button.querySelector("[data-icon-moon]").style.display = current() === "dark" ? "none" : "";
    button.querySelector("[data-icon-sun]").style.display = current() === "dark" ? "" : "none";
  }

  document.addEventListener("DOMContentLoaded", function () {
    var button = document.querySelector(".theme-toggle");
    if (!button) return;
    paint(button);
    button.addEventListener("click", function () {
      var next = current() === "dark" ? "light" : "dark";
      root.setAttribute("data-theme", next);
      try { localStorage.setItem("mcvault-theme", next); } catch (e) {}
      paint(button);
    });
  });
})();
