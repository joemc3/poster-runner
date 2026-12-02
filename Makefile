# Poster Runner: one check command and one tidy command.
#
#   make check  runs flutter analyze and flutter test in app/
#   make tidy   stops anything a session here starts: the macOS desktop app
#               run from app/build (by flutter run or directly). flutter test
#               exits on its own. It says so when there is nothing to stop.

APP_DIR := $(CURDIR)/app
BUILD_DIR := $(APP_DIR)/build/macos

.PHONY: check tidy

check:
	cd $(APP_DIR) && flutter analyze
	cd $(APP_DIR) && flutter test

tidy:
	@found=0; \
	for pattern in "$(BUILD_DIR)/Build/Products"; do \
	  pids=$$(pgrep -f "$$pattern" || true); \
	  if [ -n "$$pids" ]; then \
	    found=1; \
	    echo "Stopping $$pattern: $$pids"; \
	    kill $$pids 2>/dev/null || true; \
	  fi; \
	done; \
	if [ $$found -eq 0 ]; then echo "make tidy: nothing from this repository is running; nothing to stop."; fi; \
	echo "make tidy: no containers or shared data are used by this project."
