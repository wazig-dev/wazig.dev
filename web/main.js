// Runs the demo: starts the interface (demo/demo.wasm, a nanoui program) and
// does what it asks, which is everything that needs the browser.
import { start } from "../demo/nanoui.js";
import { Compiler } from "./compiler.js";
import { Components } from "./components.js";
import { pull } from "./oci.js";

const section = document.getElementById("demo");
const canvas = document.getElementById("demo-canvas");
const poster = document.getElementById("poster");
const note = document.getElementById("poster-note");
const status = document.getElementById("demo-status");
const at = (path) => new URL(path, document.baseURI);

let demo; // the app's functions, once it runs
let stage = { width: Infinity, open: false };

const components = new Components({
  frame: (bytes) => demo.frame(bytes),
  failed: (id, message) => demo.failed(id, message),
});

const compiler = new Compiler();

async function download(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`The server answered ${response.status}`);
  return response;
}

// Loads what `bytes` resolves to as component `id`, and tells the app.
async function add(id, bytes) {
  try {
    const info = await components.load(id, await bytes);
    await demo.loaded(id, info);
  } catch (error) {
    await demo.failed(id, error.message);
  }
}

const commands = {
  load_gallery: ({ id, name }) => add(id, download(at(`components/${name}.wasm`)).then(async (r) => new Uint8Array(await r.arrayBuffer()))),
  load_registry: ({ id, reference }) => add(id, pull(reference, document.baseURI)),
  open_source: async ({ id, name }) => {
    try {
      await demo.opened(id, await (await download(at(`components/${name}.zig`))).text());
    } catch (error) {
      await demo.failed(id, error.message);
    }
  },
  compile: async ({ id, source }) => {
    try {
      const { bytes, errors, milliseconds } = await compiler.compile(source, (progress) => demo.compilerProgress(progress));
      if (errors) return await demo.compileFailed(id, errors);
      await demo.compiled(milliseconds);
      await add(id, bytes);
    } catch (error) {
      await demo.compiled(0);
      await demo.failed(id, error.message);
    }
  },
  pick_file: () => {
    const input = document.createElement("input");
    input.type = "file";
    input.accept = ".wasm,application/wasm";
    input.multiple = true;
    input.onchange = () => addFiles(input.files);
    input.click();
  },
  unload: ({ id }) => components.unload(id),
  tick: (frame) => components.tick(frame),
  announce: ({ text }) => (status.textContent = text),
  layout: ({ stage_width, sidebar_open }) => {
    stage = { width: stage_width, open: sidebar_open };
    updateTouch();
  },
};

const Page = {
  send(command) {
    const [name] = Object.keys(command);
    commands[name](command[name]);
  },
};

async function addFiles(files) {
  for (const file of files) add(await demo.expectFile(file.name), file.arrayBuffer().then((buffer) => new Uint8Array(buffer)));
}

function listenForFiles() {
  let inside = 0;
  const hasFiles = (event) => event.dataTransfer?.types.includes("Files");
  const over = (count) => {
    inside = count;
    demo.setDropping(inside > 0);
  };
  section.addEventListener("dragenter", (event) => {
    if (hasFiles(event)) over(inside + 1);
  });
  section.addEventListener("dragleave", (event) => {
    if (hasFiles(event)) over(Math.max(0, inside - 1));
  });
  // Anywhere on the page: a near miss must not navigate away to the file.
  addEventListener("dragover", (event) => {
    if (!hasFiles(event)) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = section.contains(event.target) ? "copy" : "none";
  });
  addEventListener("drop", (event) => {
    if (!hasFiles(event)) return;
    event.preventDefault();
    over(0);
    if (section.contains(event.target)) addFiles(event.dataTransfer.files);
  });
}

// nanoui takes every wheel and touch on its canvas. Over the stage they
// should scroll the page, so there they are kept from it.
function leaveScrolling() {
  section.addEventListener("wheel", (event) => {
    if (!event.ctrlKey && event.clientX - canvas.getBoundingClientRect().left < stage.width) event.stopPropagation();
  }, { capture: true, passive: true });
  updateTouch();
}

// Up and down scrolls the page unless the sidebar, which scrolls itself, is
// open. Sideways always reaches the sliders.
function updateTouch() {
  canvas.style.touchAction = stage.open ? "none" : "pan-y";
}

// The outline is for the keyboard. A canvas that takes text would otherwise
// get one with every click.
function outlineForKeyboard() {
  addEventListener("pointerdown", () => section.classList.add("by-pointer"), true);
  addEventListener("keydown", (event) => {
    if (event.key === "Tab") section.classList.remove("by-pointer");
  }, true);
}

function watchVisibility() {
  let onScreen = true;
  const update = () => demo.setVisible(onScreen && !document.hidden);
  new IntersectionObserver(([entry]) => {
    onScreen = entry.isIntersecting;
    update();
  }).observe(canvas);
  document.addEventListener("visibilitychange", update);
}

async function run() {
  note.textContent = "Loading the demo…";
  canvas.hidden = false;
  try {
    const query = new URLSearchParams(location.search);
    const runtime = await start({
      canvas,
      url: at("demo/demo.wasm"),
      gpu: query.get("gpu") ?? "auto",
      host: { Page },
      onError: (error) => console.error(error),
    });
    demo = runtime.rpc.Demo;
    // For the browser tests.
    window.wazigDemo = demo;
  } catch (error) {
    canvas.hidden = true;
    note.textContent = "The demo needs WebGPU or WebGL 2, and this browser has neither turned on.";
    console.error(error);
    return;
  }

  if (matchMedia("(prefers-reduced-motion: reduce)").matches) demo.setPlaying(false);
  if (!(await fetch(at("compiler/compiler.json"), { method: "HEAD" })).ok) demo.compilerUnavailable();
  leaveScrolling();
  outlineForKeyboard();
  listenForFiles();
  watchVisibility();
  const id = await demo.start();
  await commands.load_gallery({ id, name: "electric" });
  poster.hidden = true;
}

run();
