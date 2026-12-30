import { readFileSync } from "node:fs";
import { expect, test } from "@playwright/test";

const site = new URL("../zig-out/site/", import.meta.url);
const component = (name) => readFileSync(new URL(`components/${name}.wasm`, site));
const fixture = (name) => readFileSync(new URL(`../zig-out/tests/${name}.wasm`, import.meta.url));

// CI has no GPU, and few cores.
const patience = process.env.CI ? 45_000 : 15_000;

const state = (page) => page.evaluate(() => window.wazigDemo.state());

// Waits until `check` accepts the demo's state, and shows the state if it
// never does.
async function until(page, check, timeout = patience) {
  const end = Date.now() + timeout;
  for (;;) {
    const now = await state(page);
    if (check(now)) return;
    if (Date.now() > end) {
      const { source, ...rest } = now;
      throw new Error(`Still waiting for ${check}\n${JSON.stringify({ ...rest, source: `${source.length} bytes: ${source.slice(0, 120)}` }, null, 1)}`);
    }
    await page.waitForTimeout(50);
  }
}

async function open(page, query = "") {
  await page.goto(`./${query}`);
  await page.waitForFunction(() => window.wazigDemo);
  await until(page, ({ layers }) => layers[0]?.picture === "shapes");
}

// Where the middle of a control is on the page.
async function find(page, label) {
  let control;
  await expect
    .poll(async () => {
      control = (await page.evaluate(() => window.wazigDemo.controls())).find((item) => item.label === label);
      return Boolean(control);
    }, { message: `the canvas has "${label}"` })
    .toBe(true);
  const canvas = await page.locator("#demo-canvas").boundingBox();
  return { ...control, x: canvas.x + control.x + control.width / 2, y: canvas.y + control.y + control.height / 2 };
}

async function click(page, label) {
  const { x, y } = await find(page, label);
  await page.mouse.click(x, y);
}

// The canvas sees the mouse and the keyboard once a frame. Waits until it
// has seen everything so far, or is idle.
async function aFrame(page) {
  const { frames } = await state(page);
  for (let i = 0; i < 40; i++) {
    await page.waitForTimeout(50);
    if ((await state(page)).frames >= frames + 3) return;
  }
}

async function dropFiles(page, files) {
  const list = files.map(({ name, bytes }) => ({ name, bytes: [...bytes] }));
  await page.locator("#demo").evaluate((section, list) => {
    const dataTransfer = new DataTransfer();
    for (const { name, bytes } of list) dataTransfer.items.add(new File([new Uint8Array(bytes)], name));
    for (const type of ["dragenter", "dragover", "drop"]) {
      section.dispatchEvent(new DragEvent(type, { dataTransfer, bubbles: true, cancelable: true }));
    }
  }, list);
}

// How much of the picture between two heights (0 to 1) is lit.
async function brightness(page, from, to) {
  const png = await page.locator("#demo-canvas").screenshot();
  return page.evaluate(
    async ([base64, from, to]) => {
      const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      const image = await createImageBitmap(new Blob([bytes], { type: "image/png" }));
      const canvas = new OffscreenCanvas(image.width, image.height);
      const context = canvas.getContext("2d");
      context.drawImage(image, 0, 0);
      const top = Math.round(image.height * from);
      const { data } = context.getImageData(0, top, Math.round(image.width * 0.65), Math.round(image.height * to) - top);
      let lit = 0;
      for (let i = 0; i < data.length; i += 4) if (data[i + 2] > 150) lit += 1;
      return lit / (data.length / 4);
    },
    [png.toString("base64"), from, to],
  );
}

test("the letters light up and move @preview", async ({ page }) => {
  const problems = [];
  page.on("pageerror", (error) => problems.push(error.message));
  page.on("response", (response) => response.status() >= 400 && problems.push(`${response.status()} ${response.url()}`));
  await open(page);
  await expect(page.locator("#poster")).toBeHidden();
  const { clock } = await state(page);
  await until(page, (now) => now.clock > clock + 0.3);
  expect(await brightness(page, 0.3, 0.72)).toBeGreaterThan(0.01);
  expect(problems).toEqual([]);
});

test("a slider changes the picture", async ({ page }) => {
  await open(page);
  const { shapes } = (await state(page)).layers[0];
  const { x, y, width } = await find(page, "Arcs");
  await page.mouse.move(x - width / 2 + 60, y);
  await page.mouse.down();
  await page.mouse.move(x + width, y, { steps: 5 });
  await aFrame(page);
  await page.mouse.up();
  await until(page, ({ layers }) => layers[0].values[1] === 6 && layers[0].shapes > shapes + 500);
  await click(page, "Reset the sliders");
  await until(page, ({ layers }) => layers[0].values[1] === 3);
});

test("visuals are added by clicking and by dragging", async ({ page }) => {
  await open(page);
  await click(page, "Plasma");
  await until(page, ({ layers }) => layers[1] && layers[0].title === "Plasma" && layers[0].picture === "pixels");

  const card = await find(page, "Harmonograph");
  await page.mouse.move(card.x, card.y);
  await page.mouse.down();
  await page.mouse.move(card.x - 100, card.y, { steps: 4 });
  await aFrame(page);
  await page.mouse.move(300, 300, { steps: 6 });
  await aFrame(page);
  await page.mouse.up();
  await until(page, ({ layers }) => layers[2]?.title === "Harmonograph" && layers[2].picture === "shapes");

  await click(page, "Kaleidoscope");
  await until(page, ({ layers }) => layers[2].effect === "Kaleidoscope" && layers[2].shapes > 1000);
  await expect(page.locator("#demo-status")).toHaveText("Added Kaleidoscope");
});

test("a component file can be dropped, and other files are explained @preview", async ({ page }) => {
  await open(page);
  await dropFiles(page, [{ name: "mine.wasm", bytes: component("harmonograph") }]);
  await until(page, ({ layers }) => layers[1]?.title === "Harmonograph" && layers[1].picture === "shapes");
  await dropFiles(page, [{ name: "notes.txt", bytes: Buffer.from("hello") }]);
  await until(page, ({ problem, status }) => problem && status === "notes.txt: This is not a WebAssembly file");
  expect((await state(page)).layers).toHaveLength(2);
});

// Composes a visual and an effect into one component, as `wac` would.
function compose(visual, effect) {
  const u32 = (n) => (n < 128 ? [n] : [(n & 127) | 128, ...u32(n >>> 7)]);
  const name = (text) => [...u32(text.length), ...Buffer.from(text)];
  const section = (id, bytes) => Buffer.concat([Buffer.from([id, ...u32(bytes.length)]), Buffer.from(bytes)]);
  const types = "wazig:visual/types@0.1.0";
  const source = "wazig:visual/source@0.1.0";
  // The visual starts with the type of `types` and its import. The same go here.
  let end = 8;
  for (let i = 0; i < 2; i++) {
    let size = 0;
    let shift = 0;
    end += 1;
    do size |= (visual[end] & 127) << shift, (shift += 7); while (visual[end++] & 128);
    end += size;
  }
  return Buffer.concat([
    visual.subarray(0, end), // instance 0: types
    section(4, visual),
    section(4, effect),
    section(5, [1, 0, 0, 1, ...name(types), 5, 0]), // instance 1: the visual
    section(6, [1, 5, 0, 1, ...name(source)]), // instance 2: its source
    section(5, [1, 0, 1, 2, ...name(types), 5, 0, ...name("wazig:visual/upstream@0.1.0"), 5, 2]), // instance 3: the effect
    section(6, [1, 5, 0, 3, ...name(source)]), // instance 4: its source
    section(11, [1, 0, ...name(source), 5, 4, 0]),
  ]);
}

test("a composed component draws what the components in it make together", async ({ page }) => {
  await open(page);
  await dropFiles(page, [{ name: "composed.wasm", bytes: compose(component("electric"), component("kaleidoscope")) }]);
  await until(page, ({ layers }) => layers[1]?.title === "Kaleidoscope" && layers[1].shapes > 1000);
});

test("a component that hangs or crashes is removed, and the rest goes on", async ({ page }) => {
  await open(page);
  await dropFiles(page, [{ name: "crash.wasm", bytes: fixture("crash") }]);
  await until(page, ({ status }) => /^Crashing visual was removed\. It crashed/.test(status));
  await dropFiles(page, [
    { name: "hang.wasm", bytes: fixture("hang") },
    { name: "fine.wasm", bytes: component("harmonograph") },
  ]);
  await until(page, ({ status }) => status === "Hanging visual was removed. It took too long, so it was stopped");
  await until(page, ({ pending, layers }) => pending === 0 && layers.length === 2);
  const { layers, clock } = await state(page);
  expect(layers.map(({ title }) => title)).toEqual(["Electric wazig", "Harmonograph"]);
  await until(page, (now) => now.clock > clock + 0.2);
});

test("source compiles in the browser, and errors keep the last good one @preview", async ({ page, browserName }) => {
  test.slow();
  await open(page);
  await click(page, "Compile");
  await until(page, ({ source }) => source.includes('const word = "wazig";'));
  const { source } = await state(page);

  // Compiling the source as it is replaces the letters with themselves.
  const button = await page.evaluate(() => window.wazigDemo.controls().then((all) => all.filter(({ label }) => label === "Compile").at(-1)));
  const canvas = await page.locator("#demo-canvas").boundingBox();
  await page.mouse.click(canvas.x + button.x + button.width / 2, canvas.y + button.y + button.height / 2);
  await until(page, ({ milliseconds, pending }) => milliseconds > 0 && pending === 0, patience * 2);
  let now = await state(page);
  expect(now.errors).toBe("");
  expect(now.layers).toHaveLength(1);

  // From now on, changes compile as they are typed. A double click selects
  // the word in the first line of code, which is the third on the screen.
  const editor = await find(page, "Loading the source…");
  const left = editor.x - editor.width / 2;
  const top = editor.y - editor.height / 2;
  await page.mouse.dblclick(left + 110, top + 38);
  await until(page, ({ typing }) => typing);
  await aFrame(page);
  await page.keyboard.type("zig", { delay: 60 });
  await until(page, (now) => now.source === source.replace('"wazig"', '"zig"'));
  const { shapes } = now.layers[0];
  await until(page, ({ layers }) => layers[0].shapes < shapes * 0.75);

  const paste = async (text) => {
    await page.keyboard.press("ControlOrMeta+a");
    await aFrame(page);
    // Firefox does not let scripts make a paste event that holds anything.
    if (browserName === "firefox") await page.keyboard.insertText(text);
    else await page.evaluate((text) => {
      const clipboardData = new DataTransfer();
      clipboardData.setData("text/plain", text);
      document.activeElement.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }));
    }, text);
    await until(page, (now) => now.source === text);
  };
  await paste(source.replace('"wazig";', '"wazig"'));
  await until(page, ({ errors }) => /main\.zig:2:21: error: expected ';'/.test(errors));
  expect((await state(page)).layers[0].shapes).toBeLessThan(shapes * 0.75);

  await paste(source.replace('"Electric wazig"', '"Electric again"'));
  await until(page, ({ layers, errors }) => layers[0].title === "Electric again" && layers[0].shapes > shapes * 0.75 && errors === "");
});

test("the page scrolls from the stage, but not from the sidebar", async ({ page }) => {
  await open(page);
  await page.mouse.move(1100, 700);
  await page.mouse.wheel(0, 200);
  await page.waitForTimeout(300);
  expect(await page.evaluate(() => scrollY)).toBe(0);
  await page.mouse.move(400, 200);
  await page.mouse.wheel(0, 200);
  await expect.poll(() => page.evaluate(() => scrollY)).toBeGreaterThan(50);
});

test("with reduced motion the picture stands still until it is played", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await open(page);
  const { playing, clock } = await state(page);
  expect(playing).toBe(false);
  await page.waitForTimeout(500);
  expect((await state(page)).clock).toBe(clock);
  await click(page, "Play");
  await until(page, (now) => now.clock > clock);
});

test("on a phone the sidebar covers the stage", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 780 });
  await open(page);
  expect(await page.locator("#demo-canvas").evaluate((canvas) => canvas.style.touchAction)).toBe("pan-y");
  await click(page, "Add visuals");
  await click(page, "Plasma");
  await until(page, ({ layers }) => layers.length === 2);
  expect(await page.locator("#demo-canvas").evaluate((canvas) => canvas.style.touchAction)).toBe("none");
  await click(page, "Close the sidebar");
  await find(page, "Resolution");
});

test("without WebGPU or WebGL 2 the page says so", async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "gpu", { value: undefined });
    HTMLCanvasElement.prototype.getContext = () => null;
    OffscreenCanvas.prototype.getContext = () => null;
  });
  await page.goto("./");
  await expect(page.locator("#poster-note")).toContainText("The demo needs WebGPU or WebGL 2");
  await expect(page.locator("#demo-canvas")).toBeHidden();
});

test.describe("without JavaScript", () => {
  test.use({ javaScriptEnabled: false });

  test("the page still says what wazig is and how to install it @preview", async ({ page }) => {
    await page.goto("./");
    await expect(page.getByRole("heading", { level: 1 })).toHaveText("Wazig");
    await expect(page.locator("pre").first()).toHaveText("ghr install wazig-dev/wazig");
    await expect(page.locator(".noscript")).toBeVisible();
  });
});
