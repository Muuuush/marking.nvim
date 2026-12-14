NVIM ?= nvim
TESTS := $(sort $(wildcard tests/*_test.lua))

.PHONY: test

test:
	@fail=0; \
	for f in $(TESTS); do \
		echo "== $$f"; \
		$(NVIM) --headless -u NONE --noplugin -l "$$f" || fail=1; \
	done; \
	exit $$fail
