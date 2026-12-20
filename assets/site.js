/* One job: draw the coloured lines. They leave the MCVault screen at the top, run down the left side and each one
   ends at the section it belongs to, the way the app joins a drive to its clips. No tracking, no network. */
(function () {
  var main = document.getElementById("main");
  if (!main || !document.querySelector("[data-line]")) return;
  var NS = "http://www.w3.org/2000/svg", svg = document.createElementNS(NS, "svg");
  svg.id = "lines";
  svg.setAttribute("aria-hidden", "true");
  main.prepend(svg);

  function add(name, attrs) {
    var e = document.createElementNS(NS, name);
    for (var k in attrs) e.setAttribute(k, attrs[k]);
    svg.appendChild(e);
  }

  function draw() {
    var box = main.getBoundingClientRect(), sections = [].slice.call(document.querySelectorAll("[data-line]"));
    var screen = document.querySelector(".hero .screen").getBoundingClientRect();
    var wide = window.innerWidth >= 900, n = sections.length, gap = window.innerWidth < 1300 ? 6.5 : 8;
    svg.textContent = "";
    svg.setAttribute("width", box.width);
    svg.setAttribute("height", box.height);
    sections.forEach(function (s, i) {
      var title = s.querySelector("h2").getBoundingClientRect(), style = getComputedStyle(s.querySelector("h2"));
      var colour = getComputedStyle(s).getPropertyValue("--c").trim(), path, x, y;
      if (wide) {
        // The first section has the inside track, so no line ever crosses another.
        var track = screen.left - box.left - 34 - i * gap, top = screen.top - box.top + screen.height / 2 + ((n - 1) / 2 - i) * gap;
        x = title.left - box.left - 20;
        y = title.top - box.top + parseFloat(style.lineHeight) / 2;
        path = "M" + (screen.left - box.left) + " " + top + "H" + (track + 12) + "Q" + track + " " + top + " " + track + " " + (top + 12) +
               "V" + (y - 12) + "Q" + track + " " + y + " " + (track + 12) + " " + y + "H" + x;
      } else {
        x = title.left - box.left + 7;
        y = title.top - box.top - 18;
        path = "M0 " + y + "H" + x;
      }
      var line = { d: path, fill: "none", stroke: colour, "stroke-width": 4 };
      if (s.dataset.line === "offline") line["stroke-dasharray"] = "8 5";
      add("path", line);
      add("circle", { cx: x, cy: y, r: 6, fill: s.dataset.line === "offline" ? "#1c1c1e" : "#fff", stroke: s.dataset.line === "offline" ? colour : "#17191a", "stroke-width": 3 });
    });
  }

  new ResizeObserver(draw).observe(main);
  if (document.fonts) document.fonts.ready.then(draw);
  draw();
})();
