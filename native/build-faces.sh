#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .work/swift
swiftc -module-cache-path "$PWD/.work/swift" -O native/Faces.swift -o .work/face-detector
