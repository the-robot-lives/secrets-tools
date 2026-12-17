INSTALL_DIR ?= $(HOME)/.local/bin
LIB_DIR     ?= $(HOME)/.local/lib
RUST_DIR     = rust
RUST_BIN     = $(RUST_DIR)/target/release/infisical

.PHONY: all compile test install install-legacy install-rust install-lib clean

all: install

# Build the Rust binary
compile:
	@if ! command -v cargo >/dev/null 2>&1; then \
		echo "secret-utils: cargo not found; skipping Rust build."; \
	else \
		cd $(RUST_DIR) && cargo build --release; \
	fi

# Run unit tests: shell redaction guards + github sync schema/writer safety + Rust dc_get reveal
test:
	@bash tests/test_populate_redaction.sh
	@bash tests/test_populate_safety.sh
	@bash tests/test_github_schema.sh
	@bash tests/test_github_writer.sh
	@bash tests/test_otp_run.sh
	@if command -v cargo >/dev/null 2>&1; then \
		cd $(RUST_DIR) && cargo test is_redaction_sentinel -- --nocapture && cargo test dc_get_requires_reveal -- --nocapture; \
	else \
		echo "secret-utils: cargo not found; skipped rust tests"; \
	fi

# Install the Rust binary (default)
install: compile
	@if ! command -v cargo >/dev/null 2>&1; then \
		echo "secret-utils: cargo not found; skipping Rust install."; \
		$(MAKE) install-legacy; \
	else \
		mkdir -p $(INSTALL_DIR); \
		install -m 755 $(RUST_BIN) $(INSTALL_DIR)/infisical; \
		echo "✓ Installed infisical → $(INSTALL_DIR)/infisical"; \
		echo ""; \
		echo "Usage: infisical <command>"; \
		echo "  infisical verify   infisical fetch <path>   infisical audit"; \
		echo "  infisical populate infisical set <name>     infisical view-dc"; \
		echo "  infisical rebuild  infisical find-dc-line   infisical bootstrap"; \
		$(MAKE) install-legacy; \
	fi

install-rust: install

# Install shared library (required by legacy shell scripts)
install-lib:
	@mkdir -p $(LIB_DIR)
	@install -m 644 lib/secret-engine.sh $(LIB_DIR)/secret-engine.sh
	@echo "✓ Installed secret-engine.sh → $(LIB_DIR)/secret-engine.sh"

# Install legacy shell scripts
install-legacy: install-lib
	@mkdir -p $(INSTALL_DIR)
	# otp-run is Python 3, stdlib only (no third-party packages) — it needs
	# python3 on PATH; it stays in this install loop with the shell scripts.
	@for f in hydrate-envrc infisical-populate-secrets infisical-bootstrap infisical-fetch-secrets infisical-rebuild export-infisical-secrets infisical-view-dc infisical-find-dc-line infisical-verify infisical-set-secret infisical-audit otp-run; do \
		install -m 755 "bin/$$f" "$(INSTALL_DIR)/$$f"; \
		echo "✓ Installed $$f"; \
	done

clean:
	@cd $(RUST_DIR) && cargo clean
