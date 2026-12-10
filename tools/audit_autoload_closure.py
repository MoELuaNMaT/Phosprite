#!/usr/bin/env python3
"""
静态审计 project.godot 中全部 [autoload] 节点及其依赖闭包，
确保冷启动不会把 Project/Canvas/编辑器场景或着色器静态拉入初始化阶段。
"""

from __future__ import annotations

import argparse
from collections import deque
import glob
import os
import re
import sys


def parse_autoloads(project_godot_path: str) -> dict[str, str]:
    autoloads: dict[str, str] = {}
    in_autoload = False
    with open(project_godot_path, "r", encoding="utf-8") as f:
        for line in f:
            stripped = line.strip()
            if stripped.startswith("["):
                in_autoload = stripped == "[autoload]"
                continue
            if in_autoload and "=" in stripped:
                k, v = stripped.split("=", 1)
                autoloads[k.strip()] = v.strip().strip('"').lstrip("*")
    return autoloads


def build_symbol_maps(roots: tuple[str, ...] = ("src", "addons", "assets")) -> tuple[dict[str, str], dict[str, str]]:
    class_map: dict[str, str] = {}
    uid_map: dict[str, str] = {}
    for root_dir in roots:
        for path in glob.glob(f"{root_dir}/**/*", recursive=True):
            if os.path.isdir(path):
                continue
            res_path = "res://" + path.replace("\\", "/")
            if res_path.endswith(".gd"):
                with open(path, "r", encoding="utf-8", errors="ignore") as f:
                    for line in f:
                        code_line = line.split("#", 1)[0]
                        m = re.search(r"(?:^|\s)class_name\s+([A-Za-z_][A-Za-z0-9_]*)", code_line)
                        if m:
                            class_map[m.group(1)] = res_path
                            break
            if res_path.endswith(".uid"):
                with open(path, "r", encoding="utf-8", errors="ignore") as f:
                    uid = f.read().strip()
                    if uid.startswith("uid://"):
                        uid_map[uid] = res_path[:-4]
            elif res_path.endswith((".tscn", ".tres")):
                with open(path, "r", encoding="utf-8", errors="ignore") as f:
                    first = f.readline()
                    m = re.search(r'uid="(uid://[^"]+)"', first)
                    if m:
                        uid_map[m.group(1)] = res_path
    return class_map, uid_map


def strip_gd_strings_and_comments(text: str) -> str:
    """剥离三引号/双引号/单引号字符串字面量及 # 行注释，防止把字面量误识别为静态类依赖。"""
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if text[i : i + 3] in ('"""', "'''"):
            q = text[i : i + 3]
            i += 3
            while i < n and text[i : i + 3] != q:
                if text[i] == "\\":
                    i += 2
                else:
                    if text[i] == "\n":
                        out.append("\n")
                    i += 1
            i += 3
            out.append(" ")
        elif c in ('"', "'"):
            q = c
            i += 1
            while i < n and text[i] != q:
                if text[i] == "\\":
                    i += 2
                else:
                    if text[i] == "\n":
                        out.append("\n")
                    i += 1
            i += 1
            out.append(" ")
        elif c == "#":
            while i < n and text[i] != "\n":
                i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


class DependencyGraph:
    def __init__(self, class_map: dict[str, str], uid_map: dict[str, str]) -> None:
        self.class_map = class_map
        self.uid_map = uid_map
        self.cache: dict[str, set[str]] = {}

    def resolve_uid(self, target: str) -> str:
        if target.startswith("uid://"):
            return self.uid_map.get(target, target)
        return target

    def get_deps(self, res_path: str) -> set[str]:
        res_path = self.resolve_uid(res_path)
        if res_path in self.cache:
            return self.cache[res_path]
        fs_path = res_path.replace("res://", "")
        if not os.path.exists(fs_path) or os.path.isdir(fs_path):
            self.cache[res_path] = set()
            return self.cache[res_path]

        deps: set[str] = set()
        if res_path.endswith(".gd"):
            with open(fs_path, "r", encoding="utf-8", errors="ignore") as f:
                raw = f.read()
            for m in re.finditer(r'preload\s*\(\s*["\']([^"\']+)["\']\s*\)', raw):
                deps.add(self.resolve_uid(m.group(1)))
            for m in re.finditer(r'^\s*extends\s+["\']([^"\']+)["\']', raw, re.M):
                deps.add(self.resolve_uid(m.group(1)))
            stripped = strip_gd_strings_and_comments(raw)
            for tok in set(re.findall(r"\b([A-Z][A-Za-z0-9_]*)\b", stripped)):
                target = self.class_map.get(tok)
                if target and target != res_path:
                    deps.add(target)
        elif res_path.endswith((".tscn", ".tres")):
            with open(fs_path, "r", encoding="utf-8", errors="ignore") as f:
                raw = f.read()
            for m in re.finditer(r'ext_resource[^\n]*path="([^"]+)"', raw):
                deps.add(self.resolve_uid(m.group(1)))

        self.cache[res_path] = deps
        return deps

    def closure(self, start: str) -> set[str]:
        start = self.resolve_uid(start)
        visited = {start}
        queue = deque([start])
        while queue:
            cur = queue.popleft()
            for nxt in sorted(self.get_deps(cur)):
                if nxt not in visited:
                    visited.add(nxt)
                    queue.append(nxt)
        return visited

    def shortest_path(self, start: str, target: str) -> list[str] | None:
        start = self.resolve_uid(start)
        target = self.resolve_uid(target)
        if start == target:
            return [start]
        visited = {start}
        queue = deque([(start, [start])])
        while queue:
            cur, path = queue.popleft()
            for nxt in sorted(self.get_deps(cur)):
                if nxt == target:
                    return path + [nxt]
                if nxt not in visited:
                    visited.add(nxt)
                    queue.append((nxt, path + [nxt]))
        return None


def summarize(paths: set[str]) -> tuple[int, int, int, int, bool]:
    gd_count = sum(1 for p in paths if p.endswith(".gd"))
    tscn_count = sum(1 for p in paths if p.endswith(".tscn"))
    shader_count = sum(1 for p in paths if p.endswith(".gdshader"))
    has_project = "res://src/Classes/Project.gd" in paths
    return len(paths), gd_count, tscn_count, shader_count, has_project


def main() -> int:
    parser = argparse.ArgumentParser(description="审计 [autoload] 静态依赖闭包")
    parser.add_argument("--max-union", type=int, default=None, help="联合闭包文件数上限")
    parser.add_argument("--max-tscn", type=int, default=None, help="联合闭包 .tscn 数量上限")
    parser.add_argument("--max-shader", type=int, default=None, help="联合闭包 .gdshader 数量上限")
    parser.add_argument("--forbid-project", action="store_true", help="禁止包含 Project.gd")
    parser.add_argument("--trace", type=str, default=None, help="打印指定 Autoload 到 Project.gd 的最短路径")
    parser.add_argument(
        "--target",
        type=str,
        default="res://src/Classes/Project.gd",
        help="配合 --trace 使用的目标资源路径",
    )
    args = parser.parse_args()

    autoloads = parse_autoloads("project.godot")
    class_map, uid_map = build_symbol_maps()
    graph = DependencyGraph(class_map, uid_map)

    union_paths: set[str] = set()
    print(f"{'Autoload':20s} {'Total':>6s} {'gd':>5s} {'tscn':>5s} {'shader':>7s} {'Project':>8s}")
    print("-" * 58)
    for name, raw_path in autoloads.items():
        resolved = graph.resolve_uid(raw_path)
        cl = graph.closure(resolved)
        union_paths |= cl
        total, gd_n, tscn_n, sh_n, has_proj = summarize(cl)
        print(f"{name:20s} {total:6d} {gd_n:5d} {tscn_n:5d} {sh_n:7d} {str(has_proj):>8s}")

    u_total, u_gd, u_tscn, u_sh, u_proj = summarize(union_paths)
    print("-" * 58)
    print(f"{'UNION (ALL)':20s} {u_total:6d} {u_gd:5d} {u_tscn:5d} {u_sh:7d} {str(u_proj):>8s}")

    if args.trace:
        if args.trace not in autoloads:
            print(f"\n[ERROR] 未找到 Autoload: {args.trace}", file=sys.stderr)
            return 2
        path = graph.shortest_path(autoloads[args.trace], args.target)
        print(f"\n最短路径 ({args.trace} -> {args.target}):")
        if path is None:
            print("  无静态路径（已解耦）")
        else:
            for step in path:
                print(f"  -> {step}")

    failed = False
    if args.max_union is not None and u_total > args.max_union:
        print(f"[FAIL] 联合闭包 {u_total} 超过上限 {args.max_union}", file=sys.stderr)
        failed = True
    if args.max_tscn is not None and u_tscn > args.max_tscn:
        print(f"[FAIL] 联合闭包 .tscn 数量 {u_tscn} 超过上限 {args.max_tscn}", file=sys.stderr)
        failed = True
    if args.max_shader is not None and u_sh > args.max_shader:
        print(f"[FAIL] 联合闭包 .gdshader 数量 {u_sh} 超过上限 {args.max_shader}", file=sys.stderr)
        failed = True
    if args.forbid_project and u_proj:
        print("[FAIL] 联合闭包仍静态依赖 res://src/Classes/Project.gd", file=sys.stderr)
        failed = True

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
