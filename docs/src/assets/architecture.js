// Draws the architecture explorer. `docs/architecture.jl` makes the data.
(() => {
  "use strict";

  const SLOTS = {engine: "Engine", instrument: "Instrument", model: "Model", market: "Market data"};
  const STILL = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const CALL_MS = 110;
  const TOUR_MS = 7500;
  const PILL = 22;
  const ROW = 28;

  const make = (node, attributes, children) => {
    for (const [name, value] of Object.entries(attributes)) {
      if (name === "on") for (const [type, f] of Object.entries(value)) node.addEventListener(type, f);
      else if (value !== undefined && value !== false) node.setAttribute(name, value);
    }
    node.append(...children);
    return node;
  };
  const html = (tag, attributes = {}, ...children) =>
    make(document.createElement(tag), attributes, children);
  const svg = (tag, attributes = {}, ...children) =>
    make(document.createElementNS("http://www.w3.org/2000/svg", tag), attributes, children);

  function animate(node, frames, options) {
    if (!STILL) node.animate(frames, {fill: "backwards", easing: "ease-out", ...options});
    return node;
  }
  const appear = (node, delay, duration = 250) =>
    animate(node, [{opacity: 0}, {opacity: 1}], {delay, duration});
  const drawLine = (node, delay, duration) =>
    animate(node, [{strokeDashoffset: 1}, {strokeDashoffset: 0}], {delay, duration});

  // ---- Pictures of the calculation. Each one returns its duration. ----

  const WIDTH = 480, HEIGHT = 236, LEFT = 40, RIGHT = 462, TOP = 40, BOTTOM = 208;
  const scale = (from, to, a, b) => x => a + (x - from) / (to - from) * (b - a);
  const label = (x, y, text, anchor = "middle") =>
    svg("text", {x, y, "text-anchor": anchor}, text);

  function strikeLine(chart, y, strike) {
    chart.append(svg("line", {class: "strike", x1: LEFT, x2: RIGHT, y1: y(strike), y2: y(strike)}),
      label(LEFT - 5, y(strike) + 3, strike, "end"));
  }

  function drawTree(chart, {x, y, exercised, strike}, start) {
    const last = x.length - 1;
    const column = scale(0, last, LEFT + 8, RIGHT - 6);
    const height = scale(Math.log(x[last][0]), Math.log(x[last][last]), BOTTOM, TOP);
    const most = Math.max(...y.flat());
    const grow = 70, back = 110, turn = start + last * grow + 250;
    strikeLine(chart, p => height(Math.log(p)), strike);
    chart.append(label((LEFT + RIGHT) / 2, HEIGHT - 6, `${last} steps to the expiry`));
    const nodes = svg("g");
    x.forEach((prices, j) => prices.forEach((p, i) => {
      const [cx, cy] = [column(j), height(Math.log(p))];
      if (j < last) for (const up of [0, 1]) {
        const line = svg("line", {class: "branch", pathLength: 1, x1: cx, y1: cy,
          x2: column(j + 1), y2: height(Math.log(x[j + 1][i + up]))});
        chart.append(drawLine(line, start + j * grow, 200));
      }
      const value = svg("circle", {class: "value", cx, cy, r: 5, "fill-opacity": Math.sqrt(y[j][i] / most)});
      const early = exercised[j][i] && j < last;
      const tip = `price ${p}, option value ${y[j][i]}${early ? ", early exercise" : ""}`;
      const node = svg("g", {"data-tip": tip}, svg("circle", {class: "hit", cx, cy, r: 9}),
        svg("circle", {class: "node", cx, cy, r: 5}),
        appear(value, turn + (last - j) * back));
      if (early) node.append(appear(svg("circle", {class: "early", cx, cy, r: 7}), turn + (last - j) * back));
      nodes.append(appear(node, start + j * grow));
    }));
    chart.append(nodes);
    return turn + last * back;
  }

  function drawPaths(chart, {t, paths, pays, strike}, start) {
    const points = paths.flat().concat(strike ?? []);
    const [low, high] = [Math.min(...points), Math.max(...points)];
    const column = scale(0, t[t.length - 1], LEFT + 4, RIGHT - 8);
    const height = scale(low, high, BOTTOM, TOP);
    // Only a path of the short rate has no strike.
    const text = p => strike ? p : `${(100 * p).toFixed(1)}%`;
    if (strike) strikeLine(chart, height, strike);
    else for (const p of [low, high]) chart.append(label(LEFT - 5, height(p) + 3, text(p), "end"));
    chart.append(label(LEFT + 4, HEIGHT - 6, "today", "start"), label(RIGHT, HEIGHT - 6, "1 year", "end"));
    paths.forEach((path, i) => {
      const line = path.map((p, n) => `${column(t[n]).toFixed(1)},${height(p).toFixed(1)}`).join(" ");
      const end = path[path.length - 1];
      const shade = pays[i] ? "path pays" : "path";
      const [cx, cy] = [column(t[t.length - 1]), height(end)];
      chart.append(drawLine(svg("polyline", {class: shade, points: line, pathLength: 1}), start + i * 45, 1100),
        appear(svg("g", {class: shade, "data-tip": `path ${i + 1} ends at ${text(end)}`},
          svg("circle", {class: "hit", cx, cy, r: 9}), svg("circle", {cx, cy, r: 3.5})), start + i * 45 + 1000));
    });
    return start + paths.length * 45 + 1100;
  }

  function drawDensity(chart, {x, y, strike, call}, start) {
    const column = scale(x[0], x[x.length - 1], LEFT, RIGHT);
    const height = scale(0, Math.max(...y), BOTTOM, TOP);
    const area = keep => {
      const kept = x.map((p, i) => [p, y[i]]).filter(([p]) => keep(p));
      const line = kept.map(([p, d]) => `L${column(p)},${height(d)}`).join("");
      return `M${column(kept[0][0])},${BOTTOM}${line}L${column(kept[kept.length - 1][0])},${BOTTOM}Z`;
    };
    const rise = [{transform: "scaleY(0)"}, {transform: "scaleY(1)"}];
    const curve = [svg("path", {class: "density", d: area(() => true)}),
      svg("path", {class: "density pays", d: area(p => call ? p >= strike : p <= strike)})];
    chart.append(animate(curve[0], rise, {delay: start, duration: 900}), appear(curve[1], start + 900, 700),
      svg("line", {class: "axis", x1: LEFT, x2: RIGHT, y1: BOTTOM, y2: BOTTOM}),
      svg("line", {class: "strike", x1: column(strike), x2: column(strike), y1: TOP, y2: BOTTOM}));
    for (const p of [50, 100, 150, 200]) chart.append(label(column(p), HEIGHT - 12, p));
    const step = column(x[1]) - column(x[0]);
    x.forEach((p, i) => chart.append(svg("rect", {class: "hit", x: column(p) - step / 2, y: TOP,
      width: step, height: BOTTOM - TOP, "data-tip": `price ${p}, density ${y[i]}`})));
    return start + 1600;
  }

  const DRAW = {tree: drawTree, paths: drawPaths, density: drawDensity};

  // ---- The calls between the functions, with one lane for each argument. ----

  // Column: the longest chain of calls to the function. Row: the first free one in the lane.
  function layout(data, root, edges, width) {
    const depth = new Map([[root, 0]]);
    for (let pass = 0; pass < 10; pass++)
      for (const [a, b] of edges) depth.set(b, Math.max(depth.get(b) ?? 0, (depth.get(a) ?? 0) + 1));
    const size = f => data.functions[f].name.length * 6.7 + 20;
    const deepest = Math.max(1, ...depth.values());
    const spare = width - Math.max(...[...depth].map(([f, d]) => d === deepest ? size(f) : 0));
    const nodes = new Map(), lanes = {};
    for (const [f, d] of depth) {
      const {slot} = data.functions[f];
      const [x, w] = [d / deepest * spare, size(f)];
      const rows = lanes[slot] ??= [];
      let row = rows.findIndex(row => row.every(n => x > n.x + n.w + 14 || n.x > x + w + 14));
      if (row < 0) row = rows.push([]) - 1;
      const node = {f, slot, row, x, w};
      rows[row].push(node);
      nodes.set(f, node);
    }
    return {nodes, rows: slot => lanes[slot]?.length ?? 0};
  }

  function edgePath(a, b, nodes) {
    const side = b.y >= a.y ? 1 : -1;
    const middle = a.x + a.w / 2;
    if (a.slot === b.slot && b.row !== a.row && b.x > middle)
      return `M${middle},${a.y + side * PILL / 2}Q${middle},${b.y},${b.x},${b.y}`;
    if (a.slot === b.slot && b.row === a.row) {
      const hidden = nodes.some(n => n.slot === a.slot && n.row === a.row && n.x > a.x && n.x < b.x);
      if (!hidden) return `M${a.x + a.w},${a.y}L${b.x},${b.y}`;
      const [top, end] = [a.y - PILL / 2, b.x + b.w / 2];
      return `M${middle},${top}C${middle + 20},${top - 20},${end - 20},${top - 20},${end},${top}`;
    }
    const [x1, y1, x2, y2] = [a.x + a.w / 2, a.y + side * PILL / 2, b.x + b.w / 2, b.y - side * PILL / 2];
    const bend = side * Math.max(18, Math.abs(y2 - y1) / 2);
    return `M${x1},${y1}C${x1},${y1 + bend},${x2},${y2 - bend},${x2},${y2}`;
  }

  // ---- The explorer. ----

  function start(root, data) {
    const state = {verb: "price", focus: 0,
      choice: {engine: 1, instrument: 1, model: 0, market: 0}};
    const slots = () => data.verbs[state.verb];
    const run = (choice = state.choice) => data.runs[state.verb][slots().map(s => choice[s]).join()];
    const type = slot => data.types[slot][state.choice[slot]];
    const verbFunction = () => data.functions.findIndex(f => f.name === state.verb);

    const button = (text, attributes, f) =>
      html("button", {type: "button", ...attributes, on: {click: f}}, text);
    const verbs = Object.keys(data.verbs).map(verb => button(verb, {class: "arch-verb"}, () => {
      state.verb = verb;
      show();
    }));
    const tourButton = button("", {}, () => tour(!touring));
    const copyButton = button("Copy code", {}, copyCode);
    const wideButton = button("Full screen", {}, () =>
      document.fullscreenElement ? document.exitFullscreen() : root.requestFullscreen());
    const call = html("div", {class: "arch-call"});
    const graph = svg("svg", {class: "arch-graph", role: "group", "aria-label": "Functions that the call uses"});
    const lanes = html("div", {class: "arch-lanes"});
    const chart = html("div", {class: "arch-result", "aria-live": "polite"});
    const methods = html("div", {class: "arch-methods"});
    const tip = html("div", {class: "arch-tip", hidden: ""});
    const chips = {};

    for (const [slot, title] of Object.entries(SLOTS)) {
      const types = html("div", {class: "arch-types"}, html("div", {class: "arch-slot"}, title));
      for (const group of new Set(data.types[slot].map(t => t.group)))
        types.append(html("div", {class: "arch-group"}, html("span", {"data-type": group}, group),
          ...data.types[slot].map((t, i) => t.group === group &&
            ((chips[slot] ??= [])[i] = button(t.name, {class: "arch-chip", "data-tip": t.code}, () => {
              state.choice[slot] = i;
              show();
            }))).filter(Boolean)));
      lanes.append(html("div", {class: "arch-lane", "data-slot": slot}, types));
    }
    lanes.append(graph);
    root.append(html("div", {class: "arch-bar"}, ...verbs, html("span", {class: "arch-space"}),
      tourButton, copyButton, wideButton), call, lanes, html("div", {class: "arch-bottom"}, chart, methods), tip);

    function show(motion = true) {
      state.focus = verbFunction();
      showCall();
      showChips();
      showGraph(motion);
      showResult(motion);
      showMethods();
    }

    // The method of the verb that dispatch selects for this call.
    function selected() {
      const {methods} = data.functions[verbFunction()];
      return data.methods[run()?.used.find(m => methods.includes(m))];
    }

    function showCall() {
      const declared = selected()?.types;
      call.replaceChildren(html("span", {}, `${state.verb}(`), ...slots().map((slot, i) =>
        html("span", {class: "arch-argument", "data-slot": slot}, html("b", {}, type(slot).name),
          i < slots().length - 1 || state.verb === "simulate" ? "," : "", appear(html("small", {}, declared ? declared[i] : "no method"), 150 + i * 120, 300))),
        ...state.verb === "simulate" ? [html("span", {class: "arch-argument"}, html("b", {}, "1.0"),
          html("small", {}, "time"))] : [], html("span", {}, ")"));
    }

    function showChips() {
      const declared = (selected()?.types ?? []).join().match(/\w+/g) ?? [];
      verbs.forEach(b => b.setAttribute("aria-pressed", b.textContent === state.verb));
      for (const group of lanes.querySelectorAll("[data-type]"))
        group.classList.toggle("is-declared", declared.includes(group.dataset.type));
      for (const [slot, list] of Object.entries(chips)) list.forEach((chip, i) => {
        const used = slots().includes(slot);
        chip.disabled = !used;
        chip.setAttribute("aria-pressed", used && state.choice[slot] === i);
        chip.classList.toggle("is-invalid", run({...state.choice, [slot]: i})?.result === undefined);
      });
    }

    function showGraph(motion) {
      const {edges = [], missing} = run() ?? {missing: verbFunction()};
      const left = lanes.querySelector(".arch-types").offsetWidth + 24;
      const width = lanes.clientWidth - left - 16;
      if (width < 100) return;

      // The height of a lane is the same for each call, thus the page does not move.
      for (const lane of lanes.querySelectorAll(".arch-lane")) {
        const rows = Object.entries(data.runs).flatMap(([verb, runs]) => {
          const f = data.functions.findIndex(f => f.name === verb);
          return Object.values(runs).map(r => layout(data, f, r.edges, width).rows(lane.dataset.slot));
        });
        lane.style.minHeight = `${Math.max(...rows) * ROW + 16}px`;
      }

      const {nodes, rows} = layout(data, verbFunction(), edges, width);
      for (const node of nodes.values()) {
        const lane = lanes.querySelector(`[data-slot=${node.slot}]`);
        node.x += left;
        node.y = lane.offsetTop + lane.offsetHeight / 2 + (node.row - (rows(node.slot) - 1) / 2) * ROW;
      }
      const lines = svg("g"), pulses = svg("g"), pills = svg("g");
      const period = edges.length * CALL_MS + 2600;
      const seen = new Map([[verbFunction(), 0]]);
      edges.forEach(([a, b], i) => {
        const at = i * CALL_MS;
        if (!seen.has(b)) seen.set(b, at + CALL_MS);
        const attributes = {d: edgePath(nodes.get(a), nodes.get(b), [...nodes.values()]), pathLength: 1,
          "data-slot": data.functions[b].slot, "data-ends": `${a} ${b}`};
        const line = svg("path", {class: b === missing ? "edge is-missing" : "edge", ...attributes});
        lines.append(motion ? drawLine(line, at, 320) : line);
        if (STILL) return;
        const pulse = svg("path", {class: "pulse", ...attributes});
        pulse.animate([{strokeDashoffset: 0.12}, {strokeDashoffset: 0.12, offset: at / period},
          {strokeDashoffset: -1, offset: (at + 700) / period}, {strokeDashoffset: -1}],
          {duration: period, iterations: Infinity});
        pulses.append(pulse);
      });
      for (const [f, {x, y, w, slot}] of nodes) {
        const {name} = data.functions[f];
        const focus = () => {
          state.focus = f;
          showMethods();
        };
        const pill = svg("g", {class: f === missing ? "pill is-missing" : "pill", tabindex: 0,
          role: "button", "data-slot": slot, "data-function": f, on: {click: focus,
            keydown: e => (e.key === "Enter" || e.key === " ") && (e.preventDefault(), focus()),
            pointerenter: () => trace(f), pointerleave: () => trace()}},
          svg("rect", {x, y: y - PILL / 2, width: w, height: PILL, rx: PILL / 2}),
          svg("circle", {cx: x + 10, cy: y, r: 3}),
          svg("text", {x: x + 17, y: y + 4}, name));
        pills.append(motion ? appear(pill, seen.get(f)) : pill);
      }
      graph.replaceChildren(lines, pulses, pills);
    }

    // Shows only the calls to and from the function `f`.
    function trace(f) {
      const near = new Set([String(f)]);
      for (const line of graph.querySelectorAll("[data-ends]")) {
        const ends = line.dataset.ends.split(" ");
        const joined = f === undefined || ends.includes(String(f));
        line.classList.toggle("is-faint", !joined);
        if (joined) ends.forEach(end => near.add(end));
      }
      for (const pill of graph.querySelectorAll(".pill"))
        pill.classList.toggle("is-faint", f !== undefined && !near.has(pill.dataset.function));
    }

    function showResult(motion) {
      const r = run();
      if (r?.result === undefined) return showError(r);
      const number = html("b", {}, r.result);
      const title = state.verb === "price" ? "price" : "times × paths";
      // An engine without a `picture` method in `docs/architecture.jl` shows only the number.
      const picture = data.pictures[r.picture] ?? {caption: "This engine has no picture."};
      const drawing = svg("svg", {viewBox: `0 0 ${WIDTH} ${HEIGHT}`, role: "img", "aria-label": picture.caption});
      const end = DRAW[picture.kind]?.(drawing, picture, r.edges.length * CALL_MS / 2) ?? 700;
      chart.replaceChildren(html("div", {class: "arch-number"}, html("span", {}, title), number),
        drawing, html("p", {}, picture.caption));
      if (!motion) for (const a of chart.getAnimations({subtree: true})) a.finish();
      else if (!STILL && typeof r.result === "number") countTo(number, r.result, end);
    }

    function countTo(node, value, duration) {
      const begin = performance.now();
      const frame = now => {
        const part = Math.min(1, (now - begin) / duration);
        node.textContent = (value * (1 - (1 - part) ** 3)).toFixed(4);
        if (part < 1 && node.isConnected) requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    }

    function showError(r) {
      const text = r ? `${r.error} has no method. The ${state.verb} method calls it.` :
        `${state.verb} has no method for these types.`;
      const working = Object.entries(data.runs[state.verb]).filter(([, r]) => r.result !== undefined)
        .map(([key]) => Object.fromEntries(key.split(",").map((i, n) => [slots()[n], Number(i)])))
        .map(choice => ({choice, changes: slots().filter(s => choice[s] !== state.choice[s])}));
      const fewest = Math.min(...working.map(w => w.changes.length));
      const fixes = working.filter(w => w.changes.length === fewest).slice(0, 4).map(({choice, changes}) =>
        button(changes.map(s => data.types[s][choice[s]].name).join(" + "), {class: "arch-chip"}, () => {
          Object.assign(state.choice, choice);
          show();
        }));
      chart.replaceChildren(html("div", {class: "arch-error"}, html("strong", {}, "✕ MethodError"),
        html("span", {class: "arch-code"}, text), html("p", {}, "The nearest calls that work use:"),
        html("div", {class: "arch-fixes"}, ...fixes)));
    }

    function showMethods() {
      const f = data.functions[state.focus];
      const used = run()?.used ?? [];
      const count = f.methods.length === 1 ? "1 method" : `${f.methods.length} methods`;
      for (const pill of graph.querySelectorAll(".pill"))
        pill.classList.toggle("is-focus", Number(pill.dataset.function) === state.focus);
      methods.replaceChildren(html("div", {class: "arch-heading", "data-slot": f.slot},
        html("b", {}, f.name), html("span", {}, count)),
        ...f.methods.toSorted((a, b) => used.includes(b) - used.includes(a)).map(m => {
          const {types, file, line} = data.methods[m];
          return html("a", {class: used.includes(m) ? "is-used" : "", target: "_blank", rel: "noopener",
            href: `${data.source}${file}#L${line}`}, html("span", {class: "arch-code"}, `${f.name}(${types.join(", ")})`),
            html("small", {}, `${used.includes(m) ? "● this call uses it, " : ""}${file.split("/").pop()}:${line}`));
        }));
    }

    async function copyCode() {
      const lines = slots().map(slot => `${slot} = ${type(slot).code}`);
      const random = lines.some(line => line.includes("Xoshiro")) ? ["using Random: Xoshiro"] : [];
      const names = slots().concat(state.verb === "simulate" ? "1.0" : []);
      await navigator.clipboard.writeText(
        ["using FinancialDerivatives", ...random, "", ...lines, `${state.verb}(${names.join(", ")})`].join("\n"));
      copyButton.textContent = "Copied";
      setTimeout(() => copyButton.textContent = "Copy code", 1500);
    }

    // The tour shows one call after the other, until the reader uses the explorer.
    const stops = Object.entries(data.runs).flatMap(([verb, runs]) => Object.entries(runs)
      .filter(([, r]) => r.result !== undefined).map(([key]) => [verb, key.split(",").map(Number)]));
    let touring = false, visible = false, stop, timer;
    function tour(on) {
      touring = on;
      tourButton.textContent = on ? "❚❚ Pause tour" : "▶ Tour";
      clearInterval(timer);
      const current = slots().map(slot => state.choice[slot]).join();
      stop = stops.findIndex(([verb, key]) => verb === state.verb && key.join() === current);
      if (on) timer = setInterval(() => {
        if (!visible || document.hidden) return;
        // The step has no common factor with most lengths, thus two calls in a row are different.
        const [verb, key] = stops[(stop += 7) % stops.length];
        state.verb = verb;
        data.verbs[verb].forEach((slot, i) => state.choice[slot] = key[i]);
        show();
      }, TOUR_MS);
    }
    root.addEventListener("pointerdown", e => e.target !== tourButton && touring && tour(false));
    root.addEventListener("keydown", e => e.target !== tourButton && touring && tour(false));

    root.addEventListener("pointermove", e => {
      const target = e.target.closest("[data-tip]");
      tip.hidden = !target;
      if (!target) return;
      const box = root.getBoundingClientRect();
      tip.textContent = target.dataset.tip;
      tip.style.left = `${Math.min(e.clientX - box.left + 14, box.width - tip.offsetWidth - 8)}px`;
      tip.style.top = `${e.clientY - box.top + root.scrollTop + 18}px`;
    });
    root.addEventListener("pointerleave", () => tip.hidden = true);

    // The first animation and the tour start when the reader gets to the explorer.
    let width = 0, started = false;
    tour(false);
    show(false);
    new ResizeObserver(() => {
      if (width && lanes.clientWidth !== width) showGraph(false);
      width = lanes.clientWidth;
    }).observe(lanes);
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      if (!visible || started) return;
      started = true;
      show();
      tour(!STILL);
    }, {threshold: 0.3}).observe(root);
  }

  document.addEventListener("DOMContentLoaded", () => {
    for (const root of document.querySelectorAll(".arch"))
      start(root, JSON.parse(root.querySelector("script").textContent));
  });
})();
