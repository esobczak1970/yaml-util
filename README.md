# yaml-util

[![Go Reference](https://pkg.go.dev/badge/github.com/esobczak1970/yaml-util.svg)](https://pkg.go.dev/github.com/esobczak1970/yaml-util)

`yaml-util` is a Go module for transforming YAML into compact, expanded, or
annotated forms.

## Requirements

- Go (version from `.go-version`) (required).
- `gopkg.in/yaml.v3`.

## Packages

### `minify`

Compacts YAML while preserving its parsed structure.

```go
minified, err := minify.Minify(input)
```

### `maxify`

Expands YAML into a more readable block-oriented form.

```go
expanded, err := maxify.Maxify(input)
expandedTwoSpaces, err := maxify.WithIndent(input, 2)

opts := maxify.DefaultOptions()
opts.Indent = 2
expandedCustom, err := maxify.MaxifyWithOptions(input, opts)
```

### `verbose`

Adds structure/type-oriented comments using configurable options.

Quoted scalar values and mapping keys are escaped when generating verbose YAML.
This prevents embedded quotes, backslashes, and newlines from creating new
configuration entries or invalid output. Review the resulting YAML before
using it as a security-sensitive configuration file.

```go
output, err := verbose.MakeVerbose(input)

opts := verbose.DefaultOptions()
output, err = verbose.MakeVerboseWithOptions(input, opts)
```

## Installation

```bash
go get github.com/esobczak1970/yaml-util
```

## Development

Make selects the exact installed Go version in `.go-version`, matching
`gofmt` and the pinned v2 linter. It also reuses the verified shared cache
at `$HOME/.local/go-toolchains/go-<version>` (override with
`GO_TOOLCHAIN_INSTALL_ROOT`) or an exact existing legacy CIP cache.
Routine checks never download a compiler or rewrite global Go settings.
If neither local installation matches, explicitly run `make toolchain-setup`.
The legacy `bash scripts/setup.sh` uses the same selector and downloads only
project dependencies; `make toolchain-test` and `make setup-toolchain-test`
verify selection and setup with synthetic executables.

Use the root Makefile:

```bash
make help
make doctor
make deps
make tools
make test
make test-race
make coverage
make lint
make modernize-check
make check
```

`make modernize-check` runs `go fix -diff ./...` without changing source; it
fails when the pinned Go toolchain recommends modernizations. Review the diff
before applying `go fix ./...`, then run `make check` again.

Use `make upgrade` for an explicit compatible patch update, module verification,
and the quality gate with race tests. The older improvised `scripts/Make.sh`
scaffold is retired: all its source files are tracked, dependencies use
`make deps` or `make upgrade`, and normal setup never creates placeholder code.

Run a specific package directly when needed:

```bash
go test ./minify
go test ./maxify
go test ./verbose
```

## Repository layout

```text
yaml-util/
├── maxify/
├── minify/
├── verbose/
├── scripts/
├── Makefile
├── go.mod
└── go.sum
```

The package tests are the best executable reference for edge cases involving
anchors, aliases, scalar types, formatting, and invalid input.

## Contributing

Before submitting a change:

1. Run `make check`.
2. Add or update tests for behavior changes.
3. Keep exported APIs documented.
4. Update this README when public behavior changes.

## License

See the repository `LICENSE` file.

Go toolchain selection is centralized in `.go-version`. Module `go`/`toolchain` directives mirror that pin because Go requires literal versions. Run `make go-version-check` to verify the contract before building.
