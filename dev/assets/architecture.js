// Draws the class explorer: a class diagram that the reader can move, zoom and query.
// `docs/architecture.jl` makes the data.
(() => {
  "use strict";

  const STILL = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const NAME = 13, MEMBER = 11.5, NOTE = 10.5;
  const LINE = 17, PAD = 12, COMPARTMENT = 6, RADIUS = 9;
  const MIN_WIDTH = 132, MAX_WIDTH = 300, MAX_FUNCTIONS = 6;
  const GAP_X = 26, GAP_Y = 46, INDENT = 30, STACK_GAP = 12, TRIANGLE = 10;
  const FRAME_PAD = 22, FRAME_GAP = 80, FRAME_WIDTH = 1100;
  const MINI_WIDTH = 184, MINI_HEIGHT = 118;
  const STEREOTYPES = {"abstract type": "«abstract»", "mutable struct": "«mutable»",
    "primitive type": "«primitive»"};

  const make = (node, attributes, children) => {
    for (const [name, value] of Object.entries(attributes)) {
      if (name === "on") for (const [type, f] of Object.entries(value)) node.addEventListener(type, f);
      else if (value !== undefined && value !== null && value !== false) node.setAttribute(name, value);
    }
    node.append(...children);
    return node;
  };
  const html = (tag, attributes = {}, ...children) =>
    make(document.createElement(tag), attributes, children);
  const svg = (tag, attributes = {}, ...children) =>
    make(document.createElementNS("http://www.w3.org/2000/svg", tag), attributes, children);

  const sum = xs => xs.reduce((a, b) => a + b, 0);
  const clamp = (x, low, high) => Math.min(high, Math.max(low, x));
  const byName = (a, b) => a.localeCompare(b);
  const fade = (node, delay = 0, duration = 260) => STILL ? node :
    (node.animate([{opacity: 0}, {opacity: 1}], {delay, duration, fill: "backwards", easing: "ease-out"}), node);

  // The boxes use a monospace font, thus one width fits each character.
  let charWidth = 0.6;
  const textWidth = (text, size) => [...text].length * size * charWidth;
  function clip(text, size, room) {
    if (textWidth(text, size) <= room) return text;
    return [...text].slice(0, Math.max(1, Math.floor(room / (size * charWidth)) - 1)).join("") + "…";
  }

  // ---- The data, with the links in the two directions. ----

  function prepare(data) {
    const types = data.types.map((t, i) => ({...t, i, children: [], held: [], own: [], partners: new Map()}));
    for (const t of types) if (t.supertype !== null) types[t.supertype].children.push(t.i);
    for (const t of types) for (const f of t.fields) for (const r of f.refs)
      if (r !== t.i) types[r].held.push({from: t.i, field: f.name});
    data.methods.forEach((m, k) => {
      m.named = new Set([m.self, ...m.refs.flat()].filter(i => i !== null));
      for (const i of m.named) types[i].own.push(k);
    });
    for (const t of types) {
      const functions = new Map();
      for (const k of t.own) {
        const m = data.methods[k];
        functions.set(m.name, functions.get(m.name) || m.public);
        const others = new Set(m.self === null || m.self === t.i ? [] : [m.self]);
        m.refs.forEach(r => { if (m.self === t.i || !r.includes(t.i)) r.forEach(j => others.add(j)); });
        for (const j of others) if (j !== t.i) {
          if (!t.partners.has(j)) t.partners.set(j, new Set());
          t.partners.get(j).add(m.name);
        }
      }
      // The public functions come first.
      t.functions = [...functions].sort(([a, p], [b, q]) => (q - p) || byName(a, b));
    }
    return types;
  }

  function explorer(root, data) {
    const types = prepare(data);
    const methods = data.methods;
    const named = new Map(types.map(t => [t.name, t.i]));
    const state = {mode: "all", composition: true, internal: true, hidden: new Set(),
      hover: null, selected: null, query: ""};
    const cam = {x: 0, y: 0, k: 1};
    let bounds = {x: 0, y: 0, w: 1, h: 1}, frames = [], treeEdges = [], tips = [], links = [];
    let touched = false, first = true;

    const supertypes = i => {
      const found = [];
      for (let j = types[i].supertype; j !== null; j = types[j].supertype) found.push(j);
      return found;
    };
    const subtypes = i => types[i].children.flatMap(j => [j, ...subtypes(j)]);
    // A method for a supertype also takes the type, thus the types of its other arguments count.
    const partnersOf = i => {
      const found = new Map();
      for (const j of [i, ...supertypes(i)]) for (const [k, functions] of types[j].partners) {
        if (!found.has(k)) found.set(k, new Set());
        functions.forEach(f => found.get(k).add(f));
      }
      for (const j of [i, ...supertypes(i)]) found.delete(j);
      return found;
    };
    const shown = t => !state.hidden.has(t.namespace) && (state.internal || t.public);

    // ---- The page elements. ----

    const id = `arch-${Math.random().toString(36).slice(2, 8)}`;
    const dots = svg("pattern", {id: `${id}-dots`, width: 24, height: 24, patternUnits: "userSpaceOnUse"},
      svg("circle", {cx: 1, cy: 1, r: 1, class: "dot"}));
    const layers = Object.fromEntries(["frames", "tree", "links", "calls", "nodes", "labels"]
      .map(name => [name, svg("g", {class: `layer-${name}`})]));
    const viewport = svg("g", {}, ...Object.values(layers));
    const canvas = svg("svg", {class: "arch-canvas", role: "group",
      "aria-label": "Class diagram of the package. Each box is a type."},
    svg("defs", {}, dots), svg("rect", {class: "backdrop", width: "100%", height: "100%", fill: `url(#${id}-dots)`}),
    viewport);
    const mini = svg("svg", {class: "arch-mini", width: MINI_WIDTH, height: MINI_HEIGHT,
      "aria-hidden": "true"});
    const tip = html("div", {class: "arch-tip", hidden: true});
    const note = html("div", {class: "arch-note", "aria-live": "polite"});
    const panel = html("aside", {class: "arch-panel", "aria-label": "Details of the selected type"});
    const stage = html("div", {class: "arch-stage"}, canvas, mini, panel, tip, note);

    const nodeOf = types.map(t => svg("g", {class: "node", "data-ns": data.namespaces[t.namespace],
      "data-index": t.i, tabindex: 0, role: "button",
      "aria-label": `${t.name}, ${t.kind} in ${data.namespaces[t.namespace]}` +
        (t.supertype_name !== "Any" ? `, subtype of ${t.supertype_name}` : "")}));
    layers.nodes.append(...nodeOf);

    // ---- The toolbar. ----

    const search = html("input", {class: "arch-search", type: "search", placeholder: "Find a type",
      "aria-label": "Find a type", list: `${id}-names`});
    const names = html("datalist", {id: `${id}-names`}, ...types.map(t => html("option", {value: t.name})));
    const chips = data.namespaces.map((name, ns) => html("button", {class: "arch-chip", "data-ns": name,
      "aria-pressed": "true", title: "Show or hide the types of this module. Shift-click to show only this module."},
    html("span", {class: "swatch"}), name,
    html("small", {}, String(types.filter(t => t.namespace === ns).length))));
    const modes = [["all", "Fields and methods"], ["fields", "Fields"], ["none", "Names"]].map(([mode, text]) =>
      html("button", {"data-mode": mode, "aria-pressed": String(mode === state.mode)}, text));
    const toggle = (text, key, title) => html("button", {class: "arch-toggle", "aria-pressed": "true", title,
      on: {click: e => {
        state[key] = !state[key];
        e.currentTarget.setAttribute("aria-pressed", String(state[key]));
        key === "composition" ? paint() : relayout(true, true);
      }}}, text);
    const button = (text, title, f) => html("button", {title, "aria-label": title, on: {click: f}}, text);
    const bar = html("div", {class: "arch-bar"}, search, names,
      html("div", {class: "arch-segments", role: "group", "aria-label": "Members in the boxes"}, ...modes),
      toggle("Composition", "composition", "Show the lines from a field to the type of the field"),
      toggle("Internal types", "internal", "Show the types that the package does not export"),
    );
    stage.append(html("div", {class: "arch-controls"},
      button("−", "Zoom out", () => zoomBy(1 / 1.3)), button("+", "Zoom in", () => zoomBy(1.3)),
      button("Fit", "Show all the types", () => fit(450)),
      button("Full screen", "Show the explorer on the full screen", () =>
        document.fullscreenElement === root ? document.exitFullscreen() : root.requestFullscreen?.())));
    const legend = html("div", {class: "arch-legend", role: "group", "aria-label": "Modules"}, ...chips);
    const help = html("p", {class: "arch-help"},
      "Drag to move. Hold Ctrl and scroll, or pinch, to zoom. Click a type to see its details. ",
      "The arrow keys move along the type hierarchy.");
    root.replaceChildren(bar, legend, stage, help);

    // ---- The boxes. ----

    function measure(t) {
      const stereotype = STEREOTYPES[t.kind] ?? (t.public ? null : "«internal»");
      const fields = state.mode === "none" ? [] : t.fields;
      let functions = state.mode === "all" ? t.functions : [];
      const more = functions.length - MAX_FUNCTIONS;
      if (more > 0) functions = functions.slice(0, MAX_FUNCTIONS - 1);
      const lines = [t.name + t.parameters, ...fields.map(f => `${f.name}::${f.type}`),
        ...functions.map(([name]) => `+ ${name}()`)];
      const w = clamp(Math.max(...lines.map(line => textWidth(line, MEMBER) + 2 * PAD),
        textWidth(t.name, NAME) * 1.05 + 2 * PAD), MIN_WIDTH, MAX_WIDTH);
      const inline = textWidth(t.name + t.parameters, NAME) * 1.05 <= w - 2 * PAD;
      const head = 10 + (stereotype ? 13 : 0) + 17 + (t.parameters && !inline ? 15 : 0) + 8;
      const fieldsHeight = fields.length ? 2 * COMPARTMENT + fields.length * LINE : 0;
      const rows = functions.length + (more > 0 ? 1 : 0);
      const methodsHeight = rows ? 2 * COMPARTMENT + rows * LINE : 0;
      return {w, h: head + fieldsHeight + methodsHeight, head, stereotype, inline, fields, functions,
        more: more > 0 ? more + 1 : 0, methodsTop: head + fieldsHeight};
    }

    function drawBox(t) {
      const g = nodeOf[t.i], b = t.box;
      const top = `M0,${b.head}V${RADIUS}a${RADIUS},${RADIUS} 0 0 1 ${RADIUS},${-RADIUS}` +
        `H${b.w - RADIUS}a${RADIUS},${RADIUS} 0 0 1 ${RADIUS},${RADIUS}V${b.head}Z`;
      const room = b.w - 2 * PAD;
      const parts = [svg("rect", {class: "fill", width: b.w, height: b.h, rx: RADIUS}),
        svg("path", {class: "head", d: top})];
      let y = 10;
      if (b.stereotype) {
        y += 10;
        parts.push(svg("text", {class: "stereotype", x: b.w / 2, y}, b.stereotype));
        y += 3;
      }
      y += 14;
      const title = svg("text", {class: "title", x: b.w / 2, y}, clip(t.name, NAME, room));
      if (t.parameters && b.inline) title.append(svg("tspan", {class: "parameters"}, t.parameters));
      parts.push(title);
      if (t.parameters && !b.inline)
        parts.push(svg("text", {class: "parameters", x: b.w / 2, y: y + 15}, clip(t.parameters, MEMBER, room)));
      const row = (top, n) => top + COMPARTMENT + n * LINE + 12.5;
      if (b.fields.length) {
        parts.push(svg("line", {class: "rule", x1: 0, x2: b.w, y1: b.head, y2: b.head}));
        b.fields.forEach((f, n) => {
          const name = clip(f.name, MEMBER, room);
          const type = clip(f.type, MEMBER, Math.max(room - textWidth(name + "::", MEMBER), 3 * MEMBER));
          parts.push(svg("text", {class: "member", x: PAD, y: row(b.head, n)}, name,
            svg("tspan", {class: "punctuation"}, "::"),
            svg("tspan", {class: f.refs.length ? "type is-ref" : "type"}, type)));
        });
      }
      if (b.functions.length) {
        parts.push(svg("line", {class: "rule", x1: 0, x2: b.w, y1: b.methodsTop, y2: b.methodsTop}));
        b.functions.forEach(([name, open], n) => parts.push(svg("text", {class: "member", x: PAD,
          y: row(b.methodsTop, n)}, svg("tspan", {class: "visibility"}, open ? "+ " : "− "),
        clip(`${name}()`, MEMBER, room - 2 * MEMBER * charWidth))));
        if (b.more) parts.push(svg("text", {class: "more", x: PAD, y: row(b.methodsTop, b.functions.length)},
          `… ${b.more} more`));
      }
      parts.push(svg("rect", {class: "outline", width: b.w, height: b.h, rx: RADIUS}));
      g.classList.toggle("is-abstract", t.kind === "abstract type");
      g.classList.toggle("is-internal", !t.public);
      g.replaceChildren(...parts);
    }

    // ---- The layout: one frame for each module, a tree for each type hierarchy. ----

    function layoutFrame(ns) {
      const members = types.filter(t => t.shown && t.namespace === ns);
      if (!members.length) return null;
      const inside = new Set(members.map(t => t.i));
      const order = (a, b) => (b.kind === "abstract type") - (a.kind === "abstract type") || byName(a.name, b.name);
      for (const t of members) t.kids = t.children.filter(j => inside.has(j)).map(j => types[j]).sort(order);

      // A parent with three leaves or more draws them in a column, thus the tree stays narrow.
      const size = t => {
        t.kids.forEach(size);
        const leaves = t.kids.filter(c => !c.kids.length), inner = t.kids.filter(c => c.kids.length);
        t.stack = !inner.length && leaves.length >= 3;
        if (!t.kids.length) [t.sw, t.sh] = [t.box.w, t.box.h];
        else if (t.stack) {
          t.sw = Math.max(t.box.w, INDENT + Math.max(...leaves.map(c => c.box.w)));
          t.sh = t.box.h + GAP_Y / 2 + sum(leaves.map(c => c.box.h)) + STACK_GAP * (leaves.length - 1);
        } else {
          t.parts = leaves.length >= 3 ? [...inner, {group: true, kids: leaves,
            sw: INDENT + Math.max(...leaves.map(c => c.box.w)),
            sh: sum(leaves.map(c => c.box.h)) + STACK_GAP * (leaves.length - 1)}] : t.kids;
          const span = sum(t.parts.map(p => p.sw)) + GAP_X * (t.parts.length - 1);
          t.sw = Math.max(t.box.w, span);
          t.sh = t.box.h + GAP_Y + Math.max(...t.parts.map(p => p.sh));
        }
      };
      const column = (kids, x, y) => {
        for (const c of kids) {
          [c.x, c.y] = [x + INDENT, y];
          y += c.box.h + STACK_GAP;
        }
      };
      const place = (t, x, y) => {
        [t.x, t.y] = [x, y];
        if (!t.kids.length) return;
        if (t.stack) return column(t.kids, x, y + t.box.h + GAP_Y / 2);
        const span = sum(t.parts.map(p => p.sw)) + GAP_X * (t.parts.length - 1);
        let left = x + (t.sw - span) / 2;
        for (const p of t.parts) {
          p.x = left;
          p.group ? column(p.kids, left, y + t.box.h + GAP_Y) : place(p, left, y + t.box.h + GAP_Y);
          left += p.sw + GAP_X;
        }
        const anchor = p => p.group ? p.x + INDENT / 2 : p.x + p.box.w / 2;
        const center = (anchor(t.parts[0]) + anchor(t.parts.at(-1))) / 2;
        t.x = clamp(center - t.box.w / 2, x, x + t.sw - t.box.w);
      };

      const roots = members.filter(t => t.supertype === null || !inside.has(t.supertype));
      roots.forEach(size);
      const count = t => 1 + sum(t.kids.map(count));
      roots.sort((a, b) => count(b) - count(a) || order(a, b));
      const room = Math.max(FRAME_WIDTH, ...roots.map(t => t.sw));
      let x = 0, y = 0, height = 0, width = 0;
      for (const t of roots) {
        if (x > 0 && x + t.sw > room) [x, y, height] = [0, y + height + GAP_Y, 0];
        place(t, x, y);
        x += t.sw + GAP_X;
        height = Math.max(height, t.sh);
        width = Math.max(width, x - GAP_X);
      }
      return {ns, members, w: width + 2 * FRAME_PAD, h: y + height + 2 * FRAME_PAD};
    }

    // The frames sit in a grid, thus each module keeps its neighbours and the colors stay apart.
    function layout() {
      for (const t of types) {
        t.shown = shown(t);
        if (t.shown) t.box = measure(t);
      }
      const grid = data.layout.map(row => row.map(layoutFrame));
      const columns = Math.max(...grid.map(row => row.length));
      const widths = Array.from({length: columns}, (_, c) => Math.max(0, ...grid.map(row => row[c]?.w ?? 0)));
      const heights = grid.map(row => Math.max(0, ...row.map(f => f?.h ?? 0)));
      frames = [];
      let y = 0;
      grid.forEach((row, r) => {
        let x = 0;
        row.forEach((f, c) => {
          if (f) {
            [f.x, f.y] = [x, y];
            for (const t of f.members) [t.x, t.y] = [t.x + x + FRAME_PAD, t.y + y + FRAME_PAD];
            frames.push(f);
          }
          if (widths[c]) x += widths[c] + FRAME_GAP;
        });
        if (heights[r]) y += heights[r] + FRAME_GAP;
      });
      const right = Math.max(1, ...frames.map(f => f.x + f.w)), bottom = Math.max(1, ...frames.map(f => f.y + f.h));
      bounds = {x: -FRAME_GAP / 2, y: -FRAME_GAP, w: right + FRAME_GAP, h: bottom + 1.5 * FRAME_GAP};
    }

    // ---- The lines. ----

    function hierarchyLines() {
      const edges = [], heads = [];
      const center = t => t.x + t.box.w / 2;
      for (const p of types) {
        if (!p.shown || !p.kids?.length) continue;
        const bottom = p.y + p.box.h, base = bottom + TRIANGLE;
        if (p.stack) {
          const trunk = p.x + INDENT / 2;
          heads.push({p, x: trunk, y: bottom});
          for (const c of p.kids) edges.push({c, p, d: `M${c.x},${c.y + 14}H${trunk}V${base}`});
          continue;
        }
        const bus = base + (GAP_Y - TRIANGLE) / 2;
        heads.push({p, x: center(p), y: bottom});
        for (const part of p.parts) {
          if (!part.group) {
            edges.push({c: part, p, d: `M${center(part)},${part.y}V${bus}H${center(p)}V${base}`});
            continue;
          }
          const trunk = part.kids[0].x - INDENT / 2;
          for (const c of part.kids)
            edges.push({c, p, d: `M${c.x},${c.y + 14}H${trunk}V${bus}H${center(p)}V${base}`});
        }
      }
      // A supertype in a different module.
      for (const c of types) {
        const p = c.supertype === null ? null : types[c.supertype];
        if (!c.shown || !p?.shown || p.namespace === c.namespace) continue;
        const [x0, y0, x1, y1] = [center(c), c.y, center(p), p.y + p.box.h + TRIANGLE];
        const bend = Math.max(60, Math.abs(y1 - y0) / 2);
        heads.push({p, x: x1, y: y1 - TRIANGLE});
        edges.push({c, p, d: `M${x0},${y0}C${x0},${y0 - bend} ${x1},${y1 + bend} ${x1},${y1}`});
      }
      return {edges, heads};
    }

    // A composition line leaves the row of the field and ends at the title of the field type.
    function compositionLines() {
      const found = [];
      for (const t of types) {
        if (!t.shown) continue;
        t.fields.forEach((f, n) => {
          for (const r of f.refs) {
            const u = types[r];
            if (r === t.i || !u.shown) continue;
            const y0 = state.mode === "none" ? t.y + t.box.head / 2 : t.y + t.box.head + COMPARTMENT + n * LINE + 8;
            const [tc, uc] = [t.x + t.box.w / 2, u.x + u.box.w / 2];
            const above = Math.abs(uc - tc) < (t.box.w + u.box.w) / 2 + 24;
            const side = above ? 1 : Math.sign(uc - tc) || 1, end = above ? 1 : -side;
            const x0 = side > 0 ? t.x + t.box.w : t.x, start = x0 + 14 * side;
            const x1 = end > 0 ? u.x + u.box.w : u.x, y1 = u.y + u.box.head / 2;
            const bend = Math.max(44, Math.abs(x1 - start) * 0.42, above ? Math.abs(y1 - y0) * 0.28 : 0);
            found.push({from: t, to: u, field: f.name, side, x0, y0,
              d: `M${start},${y0}C${start + side * bend},${y0} ${x1 + end * bend},${y1} ${x1 + end * 4},${y1}`,
              diamond: `M${x0},${y0}l${7 * side},-4.5l${7 * side},4.5l${-7 * side},4.5Z`, end: [x1 + end * 4, y1]});
          }
        });
      }
      return found;
    }

    // Point on the border of the box of `t`, on the line to the center of `u`.
    function border(t, u) {
      const [cx, cy] = [t.x + t.box.w / 2, t.y + t.box.h / 2];
      const [dx, dy] = [u.x + u.box.w / 2 - cx, u.y + u.box.h / 2 - cy];
      const s = Math.min(Math.abs(t.box.w / 2 / (dx || 1e-9)), Math.abs(t.box.h / 2 / (dy || 1e-9)));
      return [cx + dx * s, cy + dy * s];
    }

    function drawLines() {
      const {edges, heads} = hierarchyLines();
      treeEdges = edges.map(e => ({...e, el: svg("path", {class: "edge", d: e.d})}));
      tips = heads.map(h => ({...h, el: svg("path", {class: "triangle",
        d: `M${h.x},${h.y}l-6.5,${TRIANGLE}h13Z`})}));
      layers.tree.replaceChildren(...treeEdges.map(e => e.el), ...tips.map(h => h.el));

      links = compositionLines().map(l => {
        const label = svg("text", {class: "link-label", x: l.x0 + 18 * l.side, y: l.y0 - 6,
          "text-anchor": l.side > 0 ? "start" : "end"}, l.field);
        const el = svg("g", {class: "link", "data-ns": data.namespaces[l.from.namespace]},
          svg("path", {class: "wire", d: l.d}), svg("path", {class: "diamond", d: l.diamond}),
          svg("circle", {class: "end", cx: l.end[0], cy: l.end[1], r: 3}), label);
        return {...l, el};
      });
      layers.links.replaceChildren(...links.map(l => l.el));

      const frameNodes = frames.map(f => {
        const name = data.namespaces[f.ns];
        const count = f.members.length;
        return svg("g", {class: "frame", "data-ns": name, transform: `translate(${f.x},${f.y})`},
          svg("rect", {width: f.w, height: f.h, rx: 16}),
          svg("g", {class: "frame-label"}, svg("circle", {class: "swatch", cx: 6, cy: -5, r: 5}),
            svg("text", {class: "frame-title", x: 18, y: 0}, name,
              svg("tspan", {class: "frame-count", dx: 10}, `${count} ${count === 1 ? "type" : "types"}`))));
      });
      layers.frames.replaceChildren(...frameNodes);
      apply();
      drawCalls();
    }

    // The functions that take the selected type and a different type of the package.
    function drawCalls() {
      const s = state.selected === null ? null : types[state.selected];
      if (!s?.shown) return layers.calls.replaceChildren(), layers.labels.replaceChildren();
      const lines = [], labels = [];
      for (const [j, functions] of partnersOf(s.i)) {
        const u = types[j];
        if (!u.shown) continue;
        const [a, b] = [border(s, u), border(u, s)];
        const [dx, dy] = [b[0] - a[0], b[1] - a[1]];
        const length = Math.hypot(dx, dy) || 1, bend = Math.min(90, length * 0.16);
        const q = [(a[0] + b[0]) / 2 - dy / length * bend, (a[1] + b[1]) / 2 + dx / length * bend];
        lines.push(svg("path", {class: "call", d: `M${a}Q${q} ${b}`}));
        const list = [...functions].sort(byName);
        const text = list.slice(0, 3).join(", ") + (list.length > 3 ? ", …" : "");
        const [x, y] = [(a[0] + 2 * q[0] + b[0]) / 4, (a[1] + 2 * q[1] + b[1]) / 4];
        const w = textWidth(text, NOTE) + 12;
        labels.push(svg("g", {class: "call-label", transform: `translate(${x},${y})`},
          svg("rect", {x: -w / 2, y: -9, width: w, height: 18, rx: 9}),
          svg("text", {y: 3.5, "text-anchor": "middle"}, text)));
      }
      layers.calls.replaceChildren(...lines);
      layers.labels.replaceChildren(...labels);
      if (!STILL) for (const node of [...lines, ...labels]) fade(node, 120, 300);
    }

    // ---- The emphasis of the focused type and its relatives. ----

    function relatives(i, calls) {
      const hot = new Set([i, ...supertypes(i), ...subtypes(i)]);
      for (const f of types[i].fields) f.refs.forEach(r => hot.add(r));
      for (const h of types[i].held) hot.add(h.from);
      if (calls) for (const j of partnersOf(i).keys()) hot.add(j);
      return hot;
    }

    function paint() {
      const focus = state.hover ?? state.selected;
      const hot = focus === null ? null : relatives(focus, focus === state.selected);
      const line = focus === null ? null : new Set([focus, ...supertypes(focus), ...subtypes(focus)]);
      const query = state.query.trim().toLowerCase();
      canvas.classList.toggle("has-focus", focus !== null);
      canvas.classList.toggle("has-query", focus === null && query !== "");
      canvas.classList.toggle("no-composition", !state.composition);
      for (const t of types) {
        const g = nodeOf[t.i];
        g.classList.toggle("is-hot", !!hot?.has(t.i));
        g.classList.toggle("is-focus", t.i === focus);
        g.classList.toggle("is-selected", t.i === state.selected);
        g.classList.toggle("is-match", query !== "" && t.name.toLowerCase().includes(query));
      }
      const parents = new Set();
      for (const e of treeEdges) {
        const on = !!line?.has(e.c.i) && line.has(e.p.i);
        e.el.classList.toggle("is-hot", on);
        if (on) parents.add(e.p.i);
      }
      for (const h of tips) h.el.classList.toggle("is-hot", parents.has(h.p.i));
      for (const l of links) l.el.classList.toggle("is-hot", l.from.i === focus || l.to.i === focus);
      for (const f of layers.frames.children) f.classList.toggle("is-hot",
        focus !== null && data.namespaces[types[focus].namespace] === f.dataset.ns);
    }

    // ---- The camera. ----

    const view = () => {
      const wide = stage.clientWidth > 760, open = panel.classList.contains("is-open");
      return {w: stage.clientWidth - (open && wide ? panel.offsetWidth + 16 : 0),
        h: stage.clientHeight - (open && !wide ? panel.offsetHeight : 0)};
    };

    function apply() {
      viewport.setAttribute("transform", `translate(${cam.x},${cam.y}) scale(${cam.k})`);
      dots.setAttribute("patternTransform", `translate(${cam.x},${cam.y}) scale(${cam.k})`);
      // The titles of the modules stay readable when the camera moves away.
      const s = clamp(0.7 / cam.k, 1, 5);
      for (const label of layers.frames.querySelectorAll(".frame-label"))
        label.setAttribute("transform", `translate(4,-12) scale(${s})`);
      drawWindow();
    }

    let flight = 0;
    // The flight moves the center in a straight line and changes the zoom at a constant rate.
    function fly(target, duration = 450) {
      cancelAnimationFrame(flight);
      if (STILL || !duration) return Object.assign(cam, target), apply();
      const [w, h] = [stage.clientWidth / 2, stage.clientHeight / 2];
      const from = {...cam}, start = performance.now();
      const c0 = [(w - from.x) / from.k, (h - from.y) / from.k];
      const c1 = [(w - target.x) / target.k, (h - target.y) / target.k];
      const step = now => {
        const s = Math.min(1, (now - start) / duration);
        const e = s < 0.5 ? 4 * s ** 3 : 1 - (-2 * s + 2) ** 3 / 2;
        cam.k = from.k * (target.k / from.k) ** e;
        cam.x = w - (c0[0] + (c1[0] - c0[0]) * e) * cam.k;
        cam.y = h - (c0[1] + (c1[1] - c0[1]) * e) * cam.k;
        apply();
        if (s < 1) flight = requestAnimationFrame(step);
      };
      flight = requestAnimationFrame(step);
    }

    function fit(duration = 0) {
      const {w, h} = view();
      const k = clamp(Math.min(w / bounds.w, h / bounds.h), 0.08, 1.1);
      fly({k, x: (w - bounds.w * k) / 2 - bounds.x * k, y: (h - bounds.h * k) / 2 - bounds.y * k}, duration);
    }

    function reveal(t, duration = 450) {
      const {w, h} = view();
      const k = clamp(cam.k, 0.85, 1.4);
      fly({k, x: w / 2 - (t.x + t.box.w / 2) * k, y: h / 2 - (t.y + t.box.h / 2) * k}, duration);
    }

    function inView(t) {
      const {w, h} = view();
      const [x, y] = [cam.x + t.x * cam.k, cam.y + t.y * cam.k];
      return x >= 0 && y >= 0 && x + t.box.w * cam.k <= w && y + t.box.h * cam.k <= h;
    }

    function zoomAt(x, y, factor) {
      const k = clamp(cam.k * factor, 0.08, 3);
      cam.x = x - (x - cam.x) * k / cam.k;
      cam.y = y - (y - cam.y) * k / cam.k;
      cam.k = k;
      touched = true;
      apply();
    }
    const zoomBy = factor => {
      const {w, h} = view();
      const k = clamp(cam.k * factor, 0.08, 3);
      fly({k, x: w / 2 - (w / 2 - cam.x) * k / cam.k, y: h / 2 - (h / 2 - cam.y) * k / cam.k}, 220);
    };

    // ---- The overview map. ----

    let miniScale = 1, miniWindow = null;
    function drawMini() {
      miniScale = Math.min(MINI_WIDTH / bounds.w, MINI_HEIGHT / bounds.h);
      const at = (x, y) => [(x - bounds.x) * miniScale, (y - bounds.y) * miniScale];
      const shapes = frames.map(f => svg("rect", {class: "mini-frame", "data-ns": data.namespaces[f.ns],
        x: at(f.x, f.y)[0], y: at(f.x, f.y)[1], width: f.w * miniScale, height: f.h * miniScale, rx: 3}));
      for (const t of types) if (t.shown) shapes.push(svg("rect", {class: "mini-box",
        "data-ns": data.namespaces[t.namespace], x: at(t.x, t.y)[0], y: at(t.x, t.y)[1],
        width: Math.max(1, t.box.w * miniScale), height: Math.max(1, t.box.h * miniScale)}));
      miniWindow = svg("rect", {class: "mini-window", rx: 2});
      mini.replaceChildren(...shapes, miniWindow);
      drawWindow();
    }
    function drawWindow() {
      if (!miniWindow) return;
      const {w, h} = view();
      const x = (-cam.x / cam.k - bounds.x) * miniScale, y = (-cam.y / cam.k - bounds.y) * miniScale;
      make(miniWindow, {x, y, width: w / cam.k * miniScale, height: h / cam.k * miniScale}, []);
      const [vx, vy] = [-cam.x / cam.k, -cam.y / cam.k];
      mini.classList.toggle("is-idle", vx <= bounds.x + 2 && vy <= bounds.y + 2 &&
        vx + w / cam.k >= bounds.x + bounds.w - 2 && vy + h / cam.k >= bounds.y + bounds.h - 2);
    }
    const miniMove = e => {
      const r = mini.getBoundingClientRect(), {w, h} = view();
      const [x, y] = [(e.clientX - r.left) / miniScale + bounds.x, (e.clientY - r.top) / miniScale + bounds.y];
      cancelAnimationFrame(flight);
      Object.assign(cam, {x: w / 2 - x * cam.k, y: h / 2 - y * cam.k});
      touched = true;
      apply();
    };
    mini.addEventListener("pointerdown", e => {
      mini.setPointerCapture(e.pointerId);
      miniMove(e);
      e.stopPropagation();
    });
    mini.addEventListener("pointermove", e => mini.hasPointerCapture(e.pointerId) && miniMove(e));

    // ---- The layout and the drawing, after each change of the options. ----

    function relayout(animate, refit) {
      const before = new Map(types.filter(t => t.shown).map(t => [t.i, true]));
      layout();
      for (const t of types) {
        const g = nodeOf[t.i];
        g.style.display = t.shown ? "" : "none";
        if (!t.shown) continue;
        drawBox(t);
        g.style.transition = animate && before.has(t.i) && !STILL ? "transform 0.5s cubic-bezier(.2,.7,.2,1)" : "none";
        g.style.transform = `translate(${t.x}px,${t.y}px)`;
        if (animate && !before.has(t.i)) fade(g, 250, 300);
      }
      // The tab key follows the order of the boxes on the screen.
      const order = types.filter(t => t.shown).sort((a, b) => a.namespace - b.namespace || a.y - b.y || a.x - b.x);
      layers.nodes.append(...order.map(t => nodeOf[t.i]));
      if (state.selected !== null && !types[state.selected].shown) select(null);
      drawLines();
      drawMini();
      if (animate) for (const layer of [layers.frames, layers.tree, layers.links]) fade(layer, 380, 300);
      if (first) intro();
      if (refit || first) fit(first ? 0 : 450);
      first = false;
      paint();
      const empty = !types.some(t => t.shown);
      note.textContent = empty ? "No type to show. Select a module above." : "";
      note.classList.toggle("is-on", empty);
    }

    function intro() {
      if (STILL) return;
      frames.forEach((f, n) => {
        fade(layers.frames.children[n], n * 90, 400);
        for (const t of f.members) fade(nodeOf[t.i], 150 + n * 90 + (t.y - f.y) * 0.25, 350);
      });
      for (const layer of [layers.tree, layers.links]) fade(layer, 700, 500);
    }

    // ---- The panel with the details of the selected type. ----

    function typeLink(j, suffix) {
      const u = types[j];
      return html("button", {class: "arch-type", "data-ns": data.namespaces[u.namespace],
        on: {click: () => select(j, true)}}, html("span", {class: "swatch"}), u.name, suffix ?? "");
    }

    function inline(text) {
      const found = [];
      let last = 0;
      for (const m of text.matchAll(/\[`?([^`\]]+)`?\]\(((?:[^()]|\([^()]*\))*)\)|`([^`]+)`|\*\*([^*]+)\*\*/g)) {
        found.push(text.slice(last, m.index));
        last = m.index + m[0].length;
        if (m[1] !== undefined) {
          const target = m[2].startsWith("@ref") ? m[2].slice(4).trim() || m[1] : null;
          const j = target === null ? undefined : named.get(target.split(".").at(-1));
          if (j !== undefined) found.push(typeLink(j));
          else if (/^https?:/.test(m[2])) found.push(html("a", {href: m[2], target: "_blank", rel: "noopener"}, m[1]));
          else found.push(html("code", {}, m[1]));
        } else if (m[3] !== undefined) found.push(html("code", {}, m[3]));
        else found.push(html("strong", {}, m[4]));
      }
      found.push(text.slice(last));
      return found;
    }

    const ITEM = /^([-*+]|\d+\.)\s+/;
    const paragraph = text => ITEM.test(text) ?
      html("p", {class: "arch-doc arch-item"}, ...inline(text.replace(ITEM, ""))) :
      html("p", {class: "arch-doc"}, ...inline(text));

    function signature(m, t) {
      const code = html("code", {}, m.self === t.i ? html("b", {}, m.name) : m.name, "(");
      m.arguments.forEach((a, n) => {
        if (n) code.append(", ");
        code.append(m.refs[n].includes(t.i) ? html("b", {}, a) : a);
      });
      code.append(")");
      return html("a", {class: "arch-signature", href: `${data.source}${m.file}#L${m.line}`, target: "_blank",
        rel: "noopener", title: `${m.file}, line ${m.line}`}, code);
    }

    function methodList(list, t) {
      const groups = new Map();
      for (const k of list) groups.set(methods[k].name, [...groups.get(methods[k].name) ?? [], methods[k]]);
      return [...groups].sort(([a], [b]) => byName(a, b)).map(([, group]) => html("div", {class: "arch-group"},
        ...group.sort((a, b) => byName(a.file, b.file) || a.line - b.line).map(m => signature(m, t))));
    }

    function section(title, ...content) {
      return html("section", {}, html("h4", {}, title), ...content);
    }

    function showPanel(t) {
      const ns = data.namespaces[t.namespace];
      const close = html("button", {class: "arch-close", "aria-label": "Close the details",
        on: {click: () => select(null)}}, "×");
      const tags = html("div", {class: "arch-tags"}, html("span", {class: "arch-pill", "data-ns": ns}, ns),
        html("span", {}, t.kind), t.public ? "" : html("span", {}, "internal"));
      const heading = html("h3", {}, t.name, html("span", {class: "parameters"}, t.parameters));
      const links = html("p", {class: "arch-links"});
      if (t.file) links.append(html("a", {href: `${data.source}${t.file}#L${t.line}`, target: "_blank",
        rel: "noopener"}, "Source"));
      if (t.api) links.append(html("a", {href: `${data.api}#${t.api}`}, "API reference"));
      const parts = [tags, heading, html("p", {class: "arch-module"}, t.module_name),
        ...t.doc.slice(0, 4).map(paragraph), links];

      const chain = [...supertypes(t.i)].reverse();
      const crumbs = html("div", {class: "arch-crumbs"},
        html("code", {}, chain.length ? types[chain[0]].supertype_name : t.supertype_name), " › ");
      for (const j of chain) crumbs.append(typeLink(j), " › ");
      crumbs.append(html("strong", {}, t.name));
      const hierarchy = [crumbs];
      if (t.children.length) hierarchy.push(html("div", {class: "arch-list"},
        html("span", {}, "Subtypes"), ...t.children.map(j => typeLink(j))));
      parts.push(section("Type hierarchy", ...hierarchy));

      if (t.fields.length) parts.push(section("Fields", html("dl", {class: "arch-fields"},
        ...t.fields.flatMap(f => [html("dt", {}, html("code", {}, f.name), " :: ",
          ...(f.refs.length ? [html("code", {}, f.exact), " ", ...f.refs.filter(r => r !== t.i).map(r => typeLink(r))] :
            [html("code", {}, f.exact)])), html("dd", {}, f.doc)]))));
      if (t.held.length) parts.push(section("Fields of other types",
        html("div", {class: "arch-list"}, ...t.held.map(h => typeLink(h.from, `.${h.field}`)))));
      const partners = partnersOf(t.i);
      if (partners.size) parts.push(section("Works with", html("ul", {class: "arch-partners"},
        ...[...partners].sort(([a], [b]) => byName(types[a].name, types[b].name)).map(([j, functions]) =>
          html("li", {}, typeLink(j), html("small", {}, [...functions].sort(byName).join(", ")))))));
      if (t.own.length) parts.push(section(`Methods (${t.own.length})`, ...methodList(t.own, t)));
      const seen = new Set(t.own);
      for (const j of supertypes(t.i)) {
        const list = types[j].own.filter(k => !seen.has(k));
        list.forEach(k => seen.add(k));
        if (list.length) parts.push(html("details", {class: "arch-inherited"},
          html("summary", {}, `${list.length} methods for the supertype `, html("code", {}, types[j].name)),
          ...methodList(list, types[j])));
      }
      panel.replaceChildren(close, html("div", {class: "arch-scroll"}, ...parts));
      panel.dataset.ns = ns;
    }

    // ---- The selection. ----

    function select(i, focusBox) {
      state.selected = i;
      state.hover = null;
      lockAt = pointerAt;
      hideTip();
      if (i === null) {
        panel.classList.remove("is-open");
        drawCalls();
        return paint();
      }
      showPanel(types[i]);
      panel.classList.add("is-open");
      panel.scrollTop = 0;
      drawCalls();
      paint();
      reveal(types[i]);
      if (focusBox) nodeOf[i].focus({preventScroll: true});
    }

    function showTip(t, x, y) {
      tip.replaceChildren(html("strong", {}, t.name, html("span", {}, t.parameters)),
        html("small", {}, `${t.kind} in ${data.namespaces[t.namespace]}`),
        ...(t.doc.length ? [html("p", {}, ...inline(t.doc[0].length > 180 ? t.doc[0].slice(0, 177) + "…" : t.doc[0]))] : []));
      tip.hidden = false;
      const r = stage.getBoundingClientRect();
      const [left, top] = [x - r.left + 14, y - r.top + 16];
      tip.style.left = `${Math.min(left, stage.clientWidth - tip.offsetWidth - 8)}px`;
      tip.style.top = `${top + tip.offsetHeight > stage.clientHeight ? top - tip.offsetHeight - 24 : top}px`;
    }
    const hideTip = () => { tip.hidden = true; };

    // ---- The pointer and the keys. ----

    const pointers = new Map();
    let drag = null, pinch = null, pointerAt = null, lockAt = null;
    canvas.addEventListener("pointerdown", e => {
      if (e.button !== 0) return;
      canvas.setPointerCapture(e.pointerId);
      pointers.set(e.pointerId, [e.clientX, e.clientY]);
      if (pointers.size === 1) drag = {x: e.clientX, y: e.clientY, cam: {...cam}, moved: false,
        node: e.target.closest?.(".node")};
      if (pointers.size === 2) {
        const [a, b] = [...pointers.values()];
        pinch = Math.hypot(a[0] - b[0], a[1] - b[1]);
        if (drag) drag.moved = true;
      }
      cancelAnimationFrame(flight);
    });
    canvas.addEventListener("pointermove", e => {
      if (!pointers.has(e.pointerId)) {
        pointerAt = [e.clientX, e.clientY];
        if (lockAt && Math.hypot(e.clientX - lockAt[0], e.clientY - lockAt[1]) >= 6) lockAt = null;
        const g = e.target.closest?.(".node");
        if (g && !lockAt) enter(Number(g.dataset.index), e.clientX, e.clientY);
        if (!tip.hidden && state.hover !== null) showTip(types[state.hover], e.clientX, e.clientY);
        return;
      }
      pointers.set(e.pointerId, [e.clientX, e.clientY]);
      if (pointers.size === 2) {
        const [a, b] = [...pointers.values()], r = stage.getBoundingClientRect();
        const distance = Math.hypot(a[0] - b[0], a[1] - b[1]);
        zoomAt((a[0] + b[0]) / 2 - r.left, (a[1] + b[1]) / 2 - r.top, distance / pinch);
        pinch = distance;
        return;
      }
      if (!drag) return;
      const [dx, dy] = [e.clientX - drag.x, e.clientY - drag.y];
      if (!drag.moved && Math.hypot(dx, dy) < 4) return;
      drag.moved = touched = true;
      canvas.classList.add("is-dragging");
      hideTip();
      [cam.x, cam.y] = [drag.cam.x + dx, drag.cam.y + dy];
      apply();
    });
    const release = e => {
      if (!pointers.delete(e.pointerId)) return;
      if (drag && !drag.moved && !pointers.size && e.type === "pointerup")
        select(drag.node ? Number(drag.node.dataset.index) : null);
      if (!pointers.size) {
        drag = null;
        canvas.classList.remove("is-dragging");
      }
    };
    canvas.addEventListener("pointerup", release);
    canvas.addEventListener("pointercancel", release);

    const enter = (i, x, y) => {
      if (drag?.moved || state.hover === i) return;
      state.hover = i;
      paint();
      if (x !== undefined) showTip(types[i], x, y);
    };
    const leave = () => {
      state.hover = null;
      hideTip();
      paint();
    };
    layers.nodes.addEventListener("pointerout", e => {
      const g = e.target.closest(".node");
      if (g && !g.contains(e.relatedTarget)) leave();
    });
    layers.nodes.addEventListener("focusin", e => {
      const i = Number(e.target.dataset.index);
      state.hover = i;
      paint();
      if (!inView(types[i])) reveal(types[i], 300);
    });
    layers.nodes.addEventListener("focusout", leave);
    layers.nodes.addEventListener("keydown", e => {
      const g = e.target.closest(".node");
      if (!g) return;
      const t = types[Number(g.dataset.index)];
      const go = j => {
        if (j === undefined || j === null || !types[j].shown) return;
        e.preventDefault();
        nodeOf[j].focus({preventScroll: true});
      };
      const siblings = t.supertype === null ? [] : types[t.supertype].kids?.map(c => c.i) ?? [];
      const n = siblings.indexOf(t.i);
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        select(t.i);
      } else if (e.key === "ArrowUp") go(t.supertype);
      else if (e.key === "ArrowDown") go(t.kids?.[0]?.i);
      else if (e.key === "ArrowLeft" && n > 0) go(siblings[n - 1]);
      else if (e.key === "ArrowRight" && n >= 0) go(siblings[n + 1]);
    });

    let noteTimer = 0;
    stage.addEventListener("wheel", e => {
      if (panel.contains(e.target)) return;
      if (!(e.ctrlKey || e.metaKey || document.fullscreenElement === root)) {
        note.textContent = "Hold Ctrl and scroll to zoom";
        note.classList.add("is-on");
        clearTimeout(noteTimer);
        noteTimer = setTimeout(() => note.classList.remove("is-on"), 1200);
        return;
      }
      e.preventDefault();
      const r = stage.getBoundingClientRect();
      zoomAt(e.clientX - r.left, e.clientY - r.top, Math.exp(-e.deltaY * (e.deltaMode === 1 ? 0.05 : 0.0022)));
    }, {passive: false});

    root.addEventListener("keydown", e => {
      if (e.key === "Escape") {
        if (state.query) {
          search.value = state.query = "";
          paint();
        } else select(null);
      }
    });

    search.addEventListener("input", () => {
      state.query = search.value;
      // The box under a resting pointer must not hide the matches.
      state.hover = null;
      lockAt = pointerAt;
      hideTip();
      const exact = named.get(search.value.trim());
      if (exact !== undefined && types[exact].shown) select(exact);
      else paint();
    });
    search.addEventListener("keydown", e => {
      if (e.key !== "Enter") return;
      const query = search.value.trim().toLowerCase();
      const match = types.filter(t => t.shown && t.name.toLowerCase().includes(query))
        .sort((a, b) => !a.name.toLowerCase().startsWith(query) - !b.name.toLowerCase().startsWith(query) ||
          a.name.length - b.name.length)[0];
      if (match) select(match.i);
    });

    chips.forEach((chip, ns) => chip.addEventListener("click", e => {
      if (e.shiftKey) state.hidden = new Set(data.namespaces.map((_, n) => n).filter(n => n !== ns));
      else state.hidden.has(ns) ? state.hidden.delete(ns) : state.hidden.add(ns);
      chips.forEach((c, n) => c.setAttribute("aria-pressed", String(!state.hidden.has(n))));
      relayout(true, true);
    }));
    modes.forEach(b => b.addEventListener("click", () => {
      state.mode = b.dataset.mode;
      modes.forEach(m => m.setAttribute("aria-pressed", String(m === b)));
      relayout(true, state.selected === null);
      if (state.selected !== null) reveal(types[state.selected]);
    }));

    // A resize keeps the selected type in view, or else the whole diagram until the reader moves it.
    new ResizeObserver(() => state.selected !== null ? reveal(types[state.selected], 0) :
      touched ? apply() : fit()).observe(stage);
    document.addEventListener("fullscreenchange", () => requestAnimationFrame(() => fit(300)));

    relayout(false, true);
  }

  function start() {
    for (const root of document.querySelectorAll(".arch")) {
      const source = root.querySelector('script[type="application/json"]');
      if (!source) continue;
      const context = document.createElement("canvas").getContext("2d");
      context.font = `100px ${getComputedStyle(root).getPropertyValue("--mono")}`;
      charWidth = context.measureText("MMMMMMMMMM").width / 1000;
      explorer(root, JSON.parse(source.textContent));
    }
  }

  const ready = () => (document.fonts?.ready ?? Promise.resolve()).then(start);
  document.readyState === "loading" ? document.addEventListener("DOMContentLoaded", ready) : ready();
})();
