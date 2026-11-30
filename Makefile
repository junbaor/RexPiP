# [INPUT]: Root task runner invoking server/rex_pip_server.py, xcodegen, and ios/build_and_upload_pgyer.sh
# [OUTPUT]: Standard make targets (server, ios-proj, release-pgyer, clean)
# [POS]: Developer ergonomics entrypoint at repo root
# [PROTOCOL]: Update this header on change, then check AGENTS.md

HOST ?= 0.0.0.0
PORT ?= 8787

.PHONY: server ios-proj release-pgyer clean

server:
	python3 server/rex_pip_server.py --host $(HOST) --port $(PORT)

ios-proj:
	cd ios && xcodegen generate --spec project.yml

release-pgyer:
	./ios/build_and_upload_pgyer.sh "$(DESC)"

clean:
	rm -rf server/.build ios/.build ios/RexPiP.xcodeproj
