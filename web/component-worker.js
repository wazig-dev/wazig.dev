// Runs the visual components, away from the page: a component gets the
// numbers of each frame and returns shapes or pixels, and has nothing else.
//
// Messages in:   load, unload, tick
// Messages out:  loaded, failed, frame, and enter, which says whose code is
//                about to run so that the page knows whom to blame for a hang
import { instantiateComponent } from "./component.js";

const SOURCE = /^(wazig|knots):visual\/source@0\.1\./;
const UPSTREAMS = ["wazig:visual/upstream@0.1.0", "knots:visual/upstream@0.1.0"];
const SHAPE_BYTES = 48;
const MAX_SHAPES = 8192;
const MAX_PIXELS = 1024 * 1024;
const MAX_SIDE = 2048; // the largest texture that every WebGL 2 browser has

const visuals = new Map();
let below = null;

const upstream = {
  "render-vector": (ctx) => below?.["render-vector"](ctx) ?? { __rawShapes: new Uint8Array(0), length: 0 },
  "render-pixels": (ctx) => below?.["render-pixels"](ctx) ?? { width: 0, height: 0, rgba: new Uint8Array(0) },
};
const imports = Object.fromEntries(UPSTREAMS.map((name) => [name, upstream]));

const text = (error) => {
  if (error instanceof WebAssembly.RuntimeError) return `It crashed: ${error.message}`;
  return error instanceof Error ? error.message : String(error);
};

async function load({ id, bytes }) {
  postMessage({ type: "enter", id });
  try {
    const { exports, imported } = await instantiateComponent(bytes, imports);
    const name = Object.keys(exports).find((key) => SOURCE.test(key));
    if (!name) throw new Error("This component is not a visual: it does not export wazig:visual/source");
    const source = exports[name];
    const info = source.describe();
    const visual = { source, pixels: info["preferred-output"] === 1 };
    visuals.set(id, visual);
    postMessage({
      type: "loaded",
      id,
      info: {
        name: info.id,
        title: info.title,
        summary: info.summary,
        // An effect that is composed with a visual needs none below it.
        effect: info.role === 1 && UPSTREAMS.some((name) => imported.includes(name)),
        pixels: visual.pixels,
        size: bytes.byteLength,
        params: info.params.map((p) => ({ name: p.name, min: p["min-val"], max: p["max-val"], default: p["default-val"], step: p.step })),
      },
    });
  } catch (error) {
    postMessage({ type: "failed", id, message: text(error) });
  }
  postMessage({ type: "enter", id: 0 });
}

// A frame is one buffer: a header of seq, layer count, and microseconds, then
// for each layer its id, its kind, two sizes, and its bytes.
const HEADER = 16;
const KIND_SHAPES = 0;
const KIND_PIXELS = 1;

function tick({ seq, frame, buffer }) {
  const started = performance.now();
  const parts = [];
  let size = HEADER;
  for (const layer of frame.layers) {
    const visual = visuals.get(layer.id);
    const effect = layer.effect ? visuals.get(layer.effect) : null;
    if (!visual || (layer.effect && !effect)) continue;
    const drawn = effect ?? visual;
    let blame = layer.id;
    try {
      postMessage({ type: "enter", id: layer.id });
      const params = Float32Array.from(effect ? [...layer.effect_params, ...layer.params] : layer.params);
      const ctx = {
        "time-sec": frame.time,
        "delta-sec": frame.delta,
        width: frame.width,
        height: frame.height,
        "pointer-x": frame.pointer_x,
        "pointer-y": frame.pointer_y,
        "pointer-down": frame.pointer_down,
        params,
      };
      if (effect) {
        // Draw the visual on its own once, so that its mistakes are not
        // blamed on the effect.
        const own = { ...ctx, params: Float32Array.from(layer.params) };
        const render = visual.pixels ? "render-pixels" : "render-vector";
        const result = visual.source[render](own);
        below = { "render-vector": visual.source["render-vector"], "render-pixels": visual.source["render-pixels"], [render]: () => result };
        blame = layer.effect;
        postMessage({ type: "enter", id: layer.effect });
      }
      if (visual.pixels) {
        const { width, height, rgba } = drawn.source["render-pixels"](ctx);
        if (width === 0 || height === 0) continue;
        if (width > MAX_SIDE || height > MAX_SIDE || width * height > MAX_PIXELS) throw new Error(`Its picture is too large: ${width} × ${height}`);
        if (rgba.byteLength < width * height * 4) throw new Error("Its picture has too few bytes");
        parts.push({ id: layer.id, kind: KIND_PIXELS, a: width, b: height, bytes: rgba.subarray(0, width * height * 4) });
      } else {
        const shapes = drawn.source["render-vector"](ctx);
        const count = Math.min(shapes.length, MAX_SHAPES, Math.floor(shapes.__rawShapes.byteLength / SHAPE_BYTES));
        parts.push({ id: layer.id, kind: KIND_SHAPES, a: count, b: 0, bytes: shapes.__rawShapes.subarray(0, count * SHAPE_BYTES) });
      }
      size += HEADER + parts.at(-1).bytes.byteLength;
    } catch (error) {
      visuals.delete(blame);
      postMessage({ type: "failed", id: blame, message: text(error) });
    } finally {
      below = null;
    }
  }
  postMessage({ type: "enter", id: 0 });

  if (!buffer || buffer.byteLength < size) buffer = new ArrayBuffer(Math.ceil(size * 1.25 / 4) * 4);
  const view = new DataView(buffer);
  const out = new Uint8Array(buffer);
  view.setUint32(0, seq, true);
  view.setUint32(4, parts.length, true);
  view.setUint32(8, Math.round((performance.now() - started) * 1000), true);
  let at = HEADER;
  for (const part of parts) {
    view.setUint32(at, part.id, true);
    view.setUint32(at + 4, part.kind, true);
    view.setUint32(at + 8, part.a, true);
    view.setUint32(at + 12, part.b, true);
    out.set(part.bytes, at + HEADER);
    at += HEADER + part.bytes.byteLength;
  }
  postMessage({ type: "frame", seq, size: at, buffer }, [buffer]);
}

const handlers = { load, tick, unload: ({ id }) => visuals.delete(id) };

// One message at a time, also where loading waits. Otherwise two components
// could take turns, and the wrong one would be blamed for a hang.
let queue = Promise.resolve();
onmessage = ({ data }) => {
  queue = queue.then(() => handlers[data.type](data));
};
