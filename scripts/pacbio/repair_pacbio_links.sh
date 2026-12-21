#!/usr/bin/env bash
set -euo pipefail

# 預設自動修復；MODE=check 僅檢查，不修改檔案。
# 從專案根目錄執行，或以第一個參數指定專案目錄。
# 僅修復 pacbio_results 內指向本專案 work 的符號連結。
python3 - "${1:-$(pwd)}" "${MODE:-repair}" <<'PY'
from pathlib import Path
import os
import re
import sys
import tempfile

project = Path(sys.argv[1]).resolve()
mode = sys.argv[2]
results = project / 'pacbio_results'
work = project / 'work'
if mode not in ('check', 'repair'):
    sys.exit('[ERROR] MODE 必須為 check 或 repair')
if not results.is_dir() or results.is_symlink() or not work.is_dir() or work.is_symlink():
    sys.exit('[ERROR] 專案必須包含實體 pacbio_results/ 與 work/ 資料夾')

# 不進入符號連結資料夾，避免修改 work 內的原始資料。
def scan():
    links = []
    def fail(error):
        raise error
    for root, dirs, files in os.walk(results, followlinks=False, onerror=fail):
        for name in dirs + files:
            p = Path(root) / name
            if p.is_symlink():
                links.append(p)
    return sorted(links)

# 僅依完整 Nextflow task hash 與後續路徑定位，不依檔名猜測。
def locate(p, raw):
    parts = Path(raw).parts
    candidates = set()
    for i in range(len(parts) - 2):
        if (parts[i] == 'work' and re.fullmatch(r'[0-9a-fA-F]{2}', parts[i+1])
                and re.fullmatch(r'[0-9a-fA-F]{30}', parts[i+2])):
            suffix = parts[i+1:]
            if '..' not in suffix:
                candidates.add(work.joinpath(*suffix))
    if len(candidates) != 1:
        return None
    target = candidates.pop()
    try:
        resolved = target.resolve(strict=True)
        resolved.relative_to(work)
        if resolved.is_file() or resolved.is_dir():
            return target
    except (OSError, RuntimeError, ValueError):
        pass
    return None

links = scan()
converted = valid = missing = failed = planned = 0
print(f'[INFO] Project: {project}\n[INFO] Mode: {mode}')
for p in links:
    try:
        raw = os.readlink(p)
        target = locate(p, raw)
        if target is None:
            missing += 1
            print(f'[WARN] 無法安全定位: {p.relative_to(results)} -> {raw}')
            continue
        relative = os.path.relpath(target, p.parent)
        if raw == relative and p.exists():
            valid += 1
            continue
        if mode == 'check':
            planned += 1
            print(f'[PLAN] {p.relative_to(results)} -> {relative}')
            continue
        # 在同一檔案系統建立暫存連結，再原子替換；失敗保留原連結。
        with tempfile.TemporaryDirectory(prefix='.repair-', dir=p.parent) as tmpdir:
            tmp = Path(tmpdir) / 'link'
            tmp.symlink_to(relative)
            if not p.is_symlink() or os.readlink(p) != raw:
                raise RuntimeError('連結已被其他程序修改')
            os.replace(tmp, p)
        converted += 1
        print(f'[OK] {p.relative_to(results)} -> {relative}')
    except (OSError, RuntimeError, ValueError) as exc:
        failed += 1
        print(f'[ERROR] {p}: {exc}')

remaining = scan()
broken = sum(not p.exists() for p in remaining)
absolute = sum(os.path.isabs(os.readlink(p)) for p in remaining)
print('\n===== PacBio Link Repair Summary =====')
for label, count in [('Total symbolic links', len(links)), ('Converted to relative', converted),
                     ('Already valid', valid), ('Planned', planned), ('Unresolved targets', missing),
                     ('Failed', failed), ('Remaining absolute links', absolute), ('Remaining broken links', broken)]:
    print(f'{label:28s}: {count}')
if missing or failed or broken or absolute or planned:
    print('[WARN] 尚有待處理連結；未能安全定位的連結已保留。')
    sys.exit(1)
print('[SUCCESS] 所有掃描到的符號連結均有效，且採用相對路徑。')
PY
