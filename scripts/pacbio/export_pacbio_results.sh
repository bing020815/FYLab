#!/usr/bin/env bash
set -euo pipefail

# 直接讀取 QZA 封裝內的原始資料，不依賴 QIIME 2 plugin。
# 用法：./shell_tools/export_pacbio_results.sh [project_dir]
PROJECT_DIR="${1:-$(pwd)}"
PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"

# 檢查目前環境的 Python 3 與 BIOM CLI；不需要切換 Conda 環境。
for cmd in python3 biom; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "[ERROR] 找不到 $cmd。" >&2
        exit 1
    fi
    echo "[OK] $cmd: $(command -v "$cmd")"
done
python3 --version
biom --version

python3 - "$PROJECT_DIR" <<'PY'
from pathlib import Path
import csv
import os
import shutil
import subprocess
import sys
import tempfile
from collections import Counter

import re
from zipfile import ZipFile
from uuid import UUID

project = Path(sys.argv[1])
results = project / 'pacbio_results'
output = results / 'fylab_exported'

# 固定採用官方整合 Naive Bayes 分類結果，不混用 VSEARCH。
exports = {
    'otu_table.tsv': ('dada2/dada2-ccs_table_filtered.qza', 'feature-table.biom'),
    'taxonomy.tsv': ('results/best_tax.qza', 'taxonomy.tsv'),
    'dna-sequences.fasta': ('dada2/dada2-ccs_rep_filtered.qza', 'dna-sequences.fasta'),
    'unrooted_tree.nwk': ('results/phylogeny_diversity/phylotree_mafft_unrooted.qza', 'tree.nwk'),
}
links = {
    'taxonomy_withDB.tsv': 'results/best_taxonomy_withDB.tsv',
    'merged_freq_tax.tsv': 'results/best_tax_merged_freq_tax.tsv',
    'rooted_tree.nwk': 'results/phylogeny_diversity/phylotree_mafft_rooted.nwk',
}
expected = set(exports) | set(links)


def run(*args):
    subprocess.run(args, check=True)


# 僅讀取已確認的 UUID/data/ 檔案，不解壓其他內容或 provenance。
# ZIP 讀取至 EOF 時會檢查該成員的 CRC；不等同 QIIME 2 artifact validate。
def extract_qza(source, filename, destination):
    with ZipFile(source) as archive:
        matches = [entry for entry in archive.infolist()
                   if len(entry.filename.split('/')) == 3
                   and entry.filename.split('/')[1:] == ['data', filename]
                   and not entry.is_dir()]
        if len(matches) != 1:
            raise ValueError(f'QZA 內部資料檔案不存在或不唯一：{source}: {filename}')
        entry = matches[0]
        root = entry.filename.split('/')[0]
        UUID(root)
        if f'{root}/VERSION' not in archive.namelist() or f'{root}/metadata.yaml' not in archive.namelist():
            raise ValueError(f'QZA 缺少封裝 metadata：{source}')
        if entry.file_size == 0:
            raise ValueError(f'QZA 資料檔案為空：{source}')
        with archive.open(entry) as src, destination.open('wb') as dst:
            shutil.copyfileobj(src, dst)
        print(f'[OK] Extracted: {source.name} -> {filename}')


def validate_ids(label, ids, reference):
    counts = Counter(ids)
    duplicates = sorted(k for k, v in counts.items() if v > 1)
    missing = sorted(reference - counts.keys())
    extra = sorted(counts.keys() - reference)
    print(f'[CHECK] {label}: {len(ids)} IDs; missing={len(missing)}, extra={len(extra)}, duplicate={len(duplicates)}')
    for name, values in [('missing', missing), ('extra', extra), ('duplicate', duplicates)]:
        if values:
            print(f'[WARN] {label} {name} (first 10): {values[:10]}')
    return not (missing or extra or duplicates)


def tsv_ids(path):
    with path.open(encoding='utf-8-sig', newline='') as f:
        rows = csv.reader(f, delimiter='\t')
        header = next(rows)
        if header[0].strip().lower() not in {'feature id', 'feature-id', 'featureid', 'asv', 'asv id', 'id', '#otu id', 'otu id'}:
            raise ValueError(f'無法確認 ASV ID 欄位：{path.name}: {header[0]}')
        return [row[0] for row in rows if row and row[0] and not row[0].startswith('#q2:')]


# 以標準函式庫解析 Newick tip labels，保留底線與引號內的名稱。
# 不依賴 scikit-bio；不修改樹或 branch length。
def newick_tips(path):
    tokens = re.findall(r"' (?:[^']|'')* ' | \[ [^\]]* \] | [(),:;] | [^\s(),:;\[\]']+", path.read_text(), re.X)
    tips = []
    depth = 0
    expect_tip = True
    ended = False
    for token in tokens:
        if token.startswith('['):
            continue
        if ended:
            raise ValueError(f'Newick 含多棵樹：{path}')
        if token == '(':
            depth += 1
            expect_tip = True
        elif token == ',':
            expect_tip = True
        elif token == ')':
            depth -= 1
            expect_tip = False
        elif token == ';':
            ended = True
        elif token == ':':
            if expect_tip:
                raise ValueError(f'Newick 缺少 tip label：{path}')
        elif expect_tip:
            tips.append(token[1:-1].replace("''", "'") if token.startswith("'") else token)
            expect_tip = False
        if depth < 0:
            raise ValueError(f'Newick 括號不符：{path}')
    if depth != 0 or not ended or not tips:
        raise ValueError(f'Newick 格式不完整：{path}')
    return tips


def main():
    if not results.is_dir():
        raise ValueError(f'找不到 {results}')
    # 先檢查所有來源；失效連結交由既有修復工具處理。
    missing = [str(results / p) for p in [v[0] for v in exports.values()] + list(links.values())
               if not (results / p).is_file() or not os.access(results / p, os.R_OK)]
    if missing:
        raise ValueError('來源不存在或不可讀；若為失效連結，先執行 repair_pacbio_links.sh：\n' + '\n'.join(missing))
    if output.is_symlink() or (output.exists() and not output.is_dir()):
        raise ValueError(f'輸出位置不是一般資料夾：{output}')
    if output.exists() and any(p.name not in (expected | {'otu.tsv', 'rep-seqs.fasta'}) or (p.is_dir() and not p.is_symlink()) for p in output.iterdir()):
        raise ValueError('既有輸出含非預期項目，為保護資料停止覆寫。')
    # 暫存與正式輸出位於相同檔案系統；全部轉換成功才更新。
    with tempfile.TemporaryDirectory(prefix='.fylab-export-', dir=results) as tmp:
        tmp = Path(tmp)
        stage = tmp / 'fylab_exported'
        stage.mkdir()
        for name, (source, filename) in exports.items():
            if name == 'otu_table.tsv':
                artifact = tmp / filename
                extract_qza(results / source, filename, artifact)
                run('biom', 'convert', '-i', str(artifact), '-o', str(stage / name), '--to-tsv')
            else:
                extract_qza(results / source, filename, stage / name)
        # 相對路徑以最終輸出位置計算，而非暫存位置。
        # BIOM CLI 的 TSV 含註解列及 #OTU ID 表頭；直接讀取轉換後的 ID。
        with (stage / 'otu_table.tsv').open(encoding='utf-8-sig', newline='') as f:
            rows = csv.reader(f, delimiter='\t')
            header = next((row for row in rows if row and row[0] == '#OTU ID'), None)
            if not header or len(header) < 2:
                raise ValueError('BIOM TSV 缺少有效表頭或樣本。')
            sample_ids = header[1:]
            ids = []
            for row in rows:
                if not row:
                    continue
                if len(row) != len(header) or not row[0]:
                    raise ValueError('BIOM TSV 欄位數或 ASV ID 異常。')
                ids.append(row[0])
        reference = set(ids)
        if not ids or len(reference) != len(ids) or len(set(sample_ids)) != len(sample_ids):
            raise ValueError('BIOM TSV 無 ASV 或含重複 ASV / sample ID。')
        print(f'[INFO] ASVs: {len(reference)}; samples: {len(sample_ids)}')
        checks = [validate_ids('taxonomy.tsv', tsv_ids(stage / 'taxonomy.tsv'), reference)]
        fasta_ids = [line[1:].strip().split()[0] for line in (stage / 'dna-sequences.fasta').open() if line.startswith('>')]
        checks.append(validate_ids('dna-sequences.fasta', fasta_ids, reference))
        for name, path in [('rooted_tree.nwk', results / links['rooted_tree.nwk']), ('unrooted_tree.nwk', stage / 'unrooted_tree.nwk')]:
            checks.append(validate_ids(name, newick_tips(path), reference))
        # 官方附加表保留原始格式；欄位版本可能不同，不任意推斷或重排。
        for name in ('taxonomy_withDB.tsv', 'merged_freq_tax.tsv'):
            try:
                checks.append(validate_ids(name, tsv_ids(results / links[name]), reference))
            except ValueError as exc:
                print(f'[WARN] {exc}')
                checks.append(False)
        for name, source in links.items():
            (stage / name).symlink_to(os.path.relpath(results / source, output))
        backup = tmp / 'previous'
        if output.exists():
            output.rename(backup)
        try:
            stage.rename(output)
            for name in expected:
                p = output / name
                if not p.is_file() or not os.access(p, os.R_OK) or p.stat().st_size == 0:
                    raise ValueError(f'輸出不可讀或為空：{p}')
        except Exception:
            if output.exists():
                output.rename(stage)
            if backup.exists():
                backup.rename(output)
            raise
        print(f'[INFO] 輸出位置：{output}')
        for name in sorted(expected):
            print(f'[OK] {name}')
        if not all(checks):
            print('[WARN] 已輸出原始資料，但 ASV ID 驗證有差異或無法確認；未自動篩選。')
            return 2
        print('[SUCCESS] 七個檔案已輸出，ASV ID 驗證通過。')
        return 0


try:
    sys.exit(main())
except Exception as exc:
    print(f'[ERROR] {exc}', file=sys.stderr)
    sys.exit(1)
PY
