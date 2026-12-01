# Binarios para distribuir fuera de Arch: dist/<os>-<arch>/{godot-manager,godot}[.exe]
VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo dev)
TARGETS := linux/amd64 linux/arm64 windows/amd64 windows/arm64 darwin/amd64 darwin/arm64

.PHONY: build dist clean check-fast check-task check-full
build:
	CGO_ENABLED=0 go build -trimpath -ldflags "-X main.version=$(VERSION)" -o bin/ ./cmd/...

dist:
	@for t in $(TARGETS); do \
		os=$${t%/*}; arch=$${t#*/}; \
		echo "$$os-$$arch"; \
		CGO_ENABLED=0 GOOS=$$os GOARCH=$$arch go build -trimpath \
			-ldflags "-X main.version=$(VERSION)" -o dist/$$os-$$arch/ ./cmd/... || exit 1; \
	done

clean:
	rm -rf bin dist

# Constraints (ver CONSTRAINTS.md). Versiones fijas: se bajan con `go run`, sin tocar go.mod.
STATICCHECK := go run honnef.co/go/tools/cmd/staticcheck@v0.8.2
DEADCODE := go run golang.org/x/tools/cmd/deadcode@v0.53.0
GITLEAKS := go run github.com/zricethezav/gitleaks/v8@v8.28.0
GODOT ?= godot

# Mientras se edita (segundos): formato, vet y lint.
check-fast:
	@out=$$(gofmt -l cmd internal pluginkit/*.go tools/constraints.go tools/winres.go); [ -z "$$out" ] || { echo "sin gofmt: $$out"; exit 1; }
	go vet ./...
	$(STATICCHECK) ./...

# Al terminar una tarea (menos de 90 s): tests, números que no pueden empeorar, código muerto y
# secretos en los commits que todavía no están en origin/main.
check-task: check-fast build
	go run tools/constraints.go
	@out=$$($(DEADCODE) ./...); [ -z "$$out" ] || { echo "$$out"; exit 1; }
	GM_BIN=$(CURDIR)/bin/godot-manager $(GODOT) --headless --path ui -s res://tests/run_tests.gd
	$(GODOT) --headless --path pluginkit -s res://tests/run_tests.gd
	$(GITLEAKS) git --redact --no-banner --log-opts="origin/main..HEAD" .

# En la revisión o en CI: además, secretos en toda la historia.
check-full: check-task
	$(GITLEAKS) git --redact --no-banner .
