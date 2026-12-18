#!/usr/bin/env python3
"""Work around the dead download.onnxruntime.ai host in CI builds.

flutter_onnxruntime pins masicai/onnxruntime-swift-package-manager 1.23.1.
That package declares an `onnxruntime_extensions` binary target whose zip is
downloaded from download.onnxruntime.ai, which has been serving a broken TLS
certificate and 404s since 2026-11-20. SwiftPM downloads every binary target
of a package even if unused, so clean resolves fail with:

    failed downloading 'https://download.onnxruntime.ai/pod-archive-onnxruntime-extensions-c-0.13.0.zip'

flutter_onnxruntime never uses the extensions product (upstream dropped the
target in fork tag 1.28.1 for the same reason). This script:

  1. strips the unused extensions product / targets / binary target from the
     local copy of onnxruntime-swift-package-manager 1.23.1, and
  2. points flutter_onnxruntime's Package.swift at that local copy.

The real `onnxruntime` binary target still comes from the GitHub release asset
(masicai/onnxruntime-swift-package-manager/releases/download/1.23.1/...),
so the resulting ORT version (1.23.0) is identical to the original build.
"""
import re
import sys


def remove_call_block(src, marker):
    """Remove a `.target(...)` / `.testTarget(...)` call starting at marker."""
    i = src.find(marker)
    if i < 0:
        return src, False
    line_start = src.rfind("\n", 0, i) + 1
    j = i
    depth = 0
    started = False
    while j < len(src):
        c = src[j]
        if c == "(":
            depth += 1
            started = True
        elif c == ")":
            depth -= 1
            if started and depth == 0:
                k = j + 1
                while k < len(src) and src[k] in " \t":
                    k += 1
                if k < len(src) and src[k] == ",":
                    k += 1
                while k < len(src) and src[k] in " \t":
                    k += 1
                if k < len(src) and src[k] == "\n":
                    k += 1
                return src[:line_start] + src[k:], True
        j += 1
    return src, False


def strip_extensions(pkg_swift):
    s = open(pkg_swift, encoding="utf-8").read()

    product = (
        '        .library(name: "onnxruntime_extensions",\n'
        "                 type: .static,\n"
        '                 targets: ["OnnxRuntimeExtensions"]),\n'
    )
    if product in s:
        s = s.replace(product, "")

    s, ok1 = remove_call_block(s, '.target(name: "OnnxRuntimeExtensions"')
    s, ok2 = remove_call_block(s, '.testTarget(name: "OnnxRuntimeExtensionsTests"')

    # Remove the `if let ext_pod_archive_path ... { ... } else { ... }` block.
    i = s.find("if let ext_pod_archive_path")
    removed_ext = False
    if i >= 0:
        line_start = s.rfind("\n", 0, i) + 1
        j = s.find("{", i)
        depth = 0
        while j < len(s):
            c = s[j]
            if c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    j += 1
                    m = re.match(r"\s*else\s*\{", s[j:])
                    if m:
                        j += m.end()
                        depth = 1
                        while j < len(s) and depth > 0:
                            if s[j] == "{":
                                depth += 1
                            elif s[j] == "}":
                                depth -= 1
                            j += 1
                    break
            j += 1
        s = (
            s[:line_start]
            + "// [patched] onnxruntime_extensions binary target removed: download.onnxruntime.ai is dead\n"
            + s[j:]
        )
        removed_ext = True

    open(pkg_swift, "w", encoding="utf-8").write(s)
    print(
        f"patched {pkg_swift}: targets_removed={ok1 and ok2}, extensions_binary_removed={removed_ext}"
    )


def patch_plugin(plugin_swift):
    s = open(plugin_swift, encoding="utf-8").read()
    old = '.package(url: "https://github.com/masicai/onnxruntime-swift-package-manager", exact: "1.23.1")'
    new = '.package(path: "onnxruntime-swift-package-manager")'
    if old not in s:
        raise SystemExit(f"pin line not found in {plugin_swift}")
    s = s.replace(old, new)
    open(plugin_swift, "w", encoding="utf-8").write(s)
    print(f"patched {plugin_swift}: now uses local onnxruntime-swift-package-manager")


if __name__ == "__main__":
    plugin_ios_dir = sys.argv[1]
    strip_extensions(plugin_ios_dir + "/onnxruntime-swift-package-manager/Package.swift")
    patch_plugin(plugin_ios_dir + "/Package.swift")
