# Poster Runner: one check command and one tidy command.
#
#   make check      runs the tidy test, then flutter analyze and flutter test
#                   in app/
#   make run-macos  runs `flutter run -d macos` from app/ in the background
#                   through tool/session-run.sh, which records its process ID
#   make tidy       stops what this session started, and nothing else: the
#                   processes tool/session-run.sh recorded in .session/pids,
#                   and their descendants (so a recorded flutter run and the
#                   app it launched both stop). Stops by PID only. An app
#                   started any other way (from VS Code, or by hand) keeps
#                   running, even from this checkout. A recorded PID that now
#                   belongs to another process (same PID, other start time)
#                   is skipped. It says so when nothing is recorded.
#   make test-tidy  shows the above with stand-in sleep processes and a
#                   temporary PID file
#
# Gradle daemons are left alone. They are shared by every project on this
# machine and reused across builds, so a session cannot tell which one it
# started; they stop on their own after 3 hours idle; and `gradlew --stop`
# would stop other projects' daemons too.

APP_DIR := $(CURDIR)/app


.PHONY: check tidy run-macos test-tidy

check: test-tidy
	cd $(APP_DIR) && flutter analyze
	cd $(APP_DIR) && flutter test

run-macos:
	@cd $(APP_DIR) && $(CURDIR)/tool/session-run.sh flutter run -d macos

tidy:
	@$(CURDIR)/tool/session-tidy.sh
	@echo "make tidy: no containers or shared data are used by this project."

test-tidy:
	@$(CURDIR)/tool/test-tidy.sh
