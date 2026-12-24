# Common tasks for wazig.dev. `just` lists them.

wazig_version := "1.0.0-beta.2"
wazig := env("WAZIG", "wazig")
port := "8000"

# List the recipes
default:
    @just --list --unsorted

# Install the tools with ghr
setup:
    ghr install wazig-dev/wazig@v{{ wazig_version }} cataggar/nodejs@v26.13.1
    cd tests && npm ci && npx playwright install

# Build the site into zig-out/site
build *args: _wazig
    "{{ wazig }}" build {{ args }}

# Build the site and serve it at http://127.0.0.1:8000/
serve: _wazig
    "{{ wazig }}" build serve -- --port {{ port }}

# Build wazigi for browsers into .compiler, so that the page can compile
compiler: _wazig
    WAZIG="{{ wazig }}" sh scripts/build-compiler.sh {{ wazig_version }}

# Download the components of components/registry.zon into .oci
mirror: _wazig
    rm -rf .oci
    "{{ wazig }}" build mirror -- .oci

# Run the unit tests and the script tests
test: _wazig
    "{{ wazig }}" build test --summary failures
    sh scripts/test-check.sh
    sh scripts/test-publish.sh

# Run the browser tests; `just test-browser -Dpreview` tests a preview build
test-browser *args: _wazig
    "{{ wazig }}" build install browser-tests --summary failures {{ args }}
    cd tests && npx playwright test

# Fail if anything uses Python
no-python:
    sh scripts/check.sh no-python

# Check formatting and the repository's rules
check: _wazig
    sh scripts/check.sh
    "{{ wazig }}" fmt --check build.zig build.zig.zon app components demo tests/components tools

# Format the Zig source
fmt: _wazig
    "{{ wazig }}" fmt build.zig build.zig.zon app components demo tests/components tools

# Publish zig-out/site: `just publish production zig-out/site`
publish +args:
    sh scripts/publish.sh {{ args }}

# Delete everything that was built
clean:
    rm -rf .zig-cache zig-out .cache .compiler .oci

# Stop early, with a useful message, if wazig is missing or another version.
_wazig:
    @"{{ wazig }}" env 2>/dev/null | grep -qF '.wazig_version = "{{ wazig_version }}"' || { echo 'This needs wazig {{ wazig_version }}. Run `just setup`, or set WAZIG to its path.' >&2; exit 1; }
