#!/bin/sh
# Builds the zwual-probe command-line tool from the app's own networking code.
# Output: Tools/zwual-probe/zwual-probe (git-ignored)
set -e
cd "$(dirname "$0")/.."
swiftc -O -o Tools/zwual-probe/zwual-probe \
    ZWUAL/ConnectionState.swift \
    ZWUAL/CaptivePortalService*.swift \
    ZWUAL/CertificateTrust.swift \
    ZWUAL/DefaultsKey.swift \
    ZWUAL/KeychainHelper.swift \
    ZWUAL/PortalProfile.swift \
    ZWUAL/ResponseRule.swift \
    Tools/zwual-probe/*.swift
echo "Built Tools/zwual-probe/zwual-probe"
