# wazig.dev

The source of <https://wazig.dev/>. The front page is a live demo: a WebAssembly component draws "wazig" in electric arcs, and visitors can add more visuals from a gallery or a file, or write them in Zig and compile them in the browser.

Everything is built with [wazig](https://github.com/wazig-dev/wazig).

## Build it

You need [ghr](https://github.com/cataggar/ghr) and [just](https://github.com/casey/just).

```sh
just setup      # installs wazig, Node.js, and the test browsers
just compiler   # builds wazigi for browsers, once per wazig version
just serve      # http://127.0.0.1:8000/
```

`just compiler` takes a few minutes. Without it, everything works except the Compile tab.

If you have an older wazig, [uninstall it first](https://github.com/wazig-dev/wazig/blob/main/doc/installation.md#upgrading), or set `WAZIG` to the path of the right one. `just` lists the other recipes.

## How it works

| Part | Made with |
| --- | --- |
| The pages (`app/`) | [merjs](https://github.com/cataggar/merjs), rendered to HTML at build time |
| The demo's interface (`demo/`) | [nanoui](https://github.com/cataggar/nanoui), on WebGPU or WebGL 2 |
| The visuals (`components/`) | Zig, compiled to WebAssembly components that implement [`wit/visual.wit`](wit/visual.wit) |
| The compiler in the page | `wazigi`, built for browsers by `scripts/build-compiler.sh` |

Components run in a worker (`web/component-worker.js`). They can only draw: they have no access to the network, storage, or the page. One that hangs or crashes is removed, and the rest goes on.

## Write a visual

Open the Compile tab on the site, or copy [`components/harmonograph.zig`](components/harmonograph.zig). A visual has three functions:

- `describe` returns its name and its sliders.
- `renderVector` returns shapes for one frame.
- `renderPixels` returns a picture for one frame.

Other languages work too. Wazig helps to build these visuals in [Python](https://github.com/cataggar/cpython/tree/visuals-python) and [.NET](https://github.com/cataggar/dotnet-runtime/tree/visuals-dotnet). To try them, download the components, then drag and drop the two `.wasm` files onto the demo:

```sh
ghr install wazig-dev/zabt
zabt oci pull ghcr.io/wazig-dev/visuals-python:0.1.1
zabt oci pull ghcr.io/wazig-dev/visuals-dotnet:0.1.0
```

## Publishing

Pushing to `main` publishes the site. Every pull request from a branch of this repository gets a preview at `https://wazig.dev/pr<number>/`, which is deleted when the pull request closes. Pull requests from forks are built and tested but get no preview, because previews run on the site's own domain.

The site lives on the `website` branch. That branch is always one commit without a parent, so replaced files do not pile up in the repository. `scripts/publish.sh` is the only thing that writes to it.

## Rules

There is no Python in this repository, and no built files. [AGENTS.md](AGENTS.md) has the details, and `just check` enforces them.
