APP := .build/Diffdesk.app/Contents
CATALOG := .build/Diffdesk Design.app/Contents
RESOURCES := .build/release/NativeDiffdesk_DiffdeskDesign.bundle
SIGN_IDENTITY ?= $(shell security find-identity -v -p codesigning | awk '/"Diffdesk Local"$$/ {print $$2; found=1; exit} END {if (!found) print "-"}')

.PHONY: build test catalog
build:
	swift build -c release --product DiffdeskApp
	swift build -c release --product diffdesk
	mkdir -p "$(APP)/MacOS" "$(APP)/Resources"
	rm -rf "$(APP)/Resources/NativeDiffdesk_DiffdeskDesign.bundle"
	cp -R $(RESOURCES) "$(APP)/Resources/"
	cp Diffdesk.icns "$(APP)/Resources/"
	cp .build/release/DiffdeskApp .build/release/diffdesk "$(APP)/MacOS/"
	cp Info.plist "$(APP)/"
	codesign --force --sign "$(SIGN_IDENTITY)" .build/Diffdesk.app

catalog:
	swift build -c release --product DesignCatalog
	mkdir -p "$(CATALOG)/MacOS" "$(CATALOG)/Resources"
	rm -rf "$(CATALOG)/Resources/NativeDiffdesk_DiffdeskDesign.bundle"
	cp -R $(RESOURCES) "$(CATALOG)/Resources/"
	cp -R .build/release/NativeDiffdesk_DesignCatalog.bundle "$(CATALOG)/Resources/"
	cp Diffdesk.icns "$(CATALOG)/Resources/"
	cp .build/release/DesignCatalog "$(CATALOG)/MacOS/"
	cp Info.plist "$(CATALOG)/"
	plutil -replace CFBundleName -string "Diffdesk Design" "$(CATALOG)/Info.plist"
	plutil -replace CFBundleIdentifier -string dev.atelier.diffdesk.design "$(CATALOG)/Info.plist"
	plutil -replace CFBundleExecutable -string DesignCatalog "$(CATALOG)/Info.plist"
	codesign --force --sign - ".build/Diffdesk Design.app"

test:
	swift run CoreTests
