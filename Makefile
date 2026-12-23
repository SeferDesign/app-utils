# The helper on this Mac. TEAM is your Apple Developer team id (or DEVELOPMENT_TEAM in the environment).
TEAM ?= $(DEVELOPMENT_TEAM)
# IDENTITY picks the certificate; without it, the team's "Apple Development" one is used.
IDENTITY ?=

.PHONY: help build test install uninstall

help:
	@printf '%s\n' \
		'make build                 Build sdc-update' \
		'make test                  Run the tests' \
		'make install TEAM=<id>     Install sdc-update and its launchd job' \
		'make uninstall             Remove them (the registry in ~/.sdc-update stays)'

build:
	swift build -c release --product sdc-update

test:
	swift test

install: build
	@test -n "$(TEAM)" || { echo 'Set TEAM=<your Apple Developer team id>'; exit 1; }
	"$$(swift build -c release --show-bin-path)/sdc-update" install --team "$(TEAM)" $(if $(IDENTITY),--identity "$(IDENTITY)")

uninstall:
	~/.sdc-update/bin/sdc-update uninstall
