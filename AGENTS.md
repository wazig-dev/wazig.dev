# Repository rules

wazig.dev is built with `wazig`. The front page is a live demo of WebAssembly components.

## Hard rules

- **No Python.** Do not add Python files, call `python`, `pip`, or `uv`, or add a tool that needs them, in scripts, workflows, recipes, or documentation. Write tools in Zig (`tools/`), or use a short POSIX shell script (`scripts/`). `just no-python` enforces this, and CI runs it.
- **No built files in git.** Never commit `.wasm` files, archives, or anything from `zig-out/`. The site is published to the `website` branch, which is always a single commit. `just check` enforces this too.
- **Only `scripts/publish.sh` writes to the `website` branch.** Never commit to it or push to it by hand.
- **Links inside the site are relative** (`./web/main.js`, not `/web/main.js`), because previews are served from `/pr<number>/`. `404.html` is the exception.

## Working here

- `just` lists the recipes. `just setup` installs the tools with [`ghr`](https://github.com/cataggar/ghr).
- `just serve` builds the site and serves it at <http://127.0.0.1:8000/>.
- Run `just check test` before you push, and `just test-browser` after changing `demo/`, `web/`, or `components/`.
- The wazig version is `wazig_version` in `app/config.zig`. `just check` fails if the justfile or a workflow disagrees.

## Layout

| Path | What it is |
| --- | --- |
| `app/` | The HTML pages, rendered at build time with merjs |
| `demo/` | The demo's interface: a nanoui app |
| `components/`, `wit/` | Visual components in Zig, and the interface they implement |
| `web/` | JavaScript that connects the demo to components, registries, and the compiler |
| `tools/` | Build tools in Zig |
| `scripts/` | Shell scripts for publishing and checks |
| `tests/` | Browser tests |
