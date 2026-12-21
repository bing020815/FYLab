# PacBio HiFi 16S pre-upstream SOP
用於 PacBio HiFi 16S 原始 fastq.gz 的前段分析。
```
16S rRNA gene（約 1500 bp）
[-------------------- 16S 全長 --------------------]\
        [---- V3 ----][---- V4 ----]
```

# Table of Contents:
First-setup[已設定完]
1. [|First-setup| 建立環境](#建立環境)
2. [|First-setup| 建立官方 workflow](#建立官方-workflow)
3. [|First-setup| 建立官方資料庫](#建立官方資料庫)
   
Pre-upstream[專案流程]
1. [|Pre-upstream| 建立專案](#建立專案)
2. [|Pre-upstream| 官方nextflow](#官方nextflow)
3. [|Pre-upstream| Taxonomy 檔案資料整理](#Taxonomy-檔案資料整理)
4. [|Post-upstream| 接續模型分類流程](#接續模型分類流程)

# HiFi 
由 PacBio SMRT 定序技術產生的長片段、高準確度基因定序數據。
* 透過「環形一致性定序（CCS）」技術，將單一 DNA 分子重複讀取並校正，廣泛應用於基因組組裝、變異檢測、以及單倍型定相。

![hifi reads](../img/hifi_reads.png)
* [Wenger, A.M., Peluso, P., Rowell, W.J. et al. Accurate circular consensus long-read sequencing improves variant detection and assembly of a human genome. Nat Biotechnol 37, 1155–1162 (2019)](https://doi.org/10.1038/s41587-019-0217-9
        
        )

<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>


# 建立環境
建立 pacbio16s conda 環境
```bash
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/setup_pacbio_env.sh
chmod +x setup_pacbio_env.sh
./setup_pacbio_env.sh
```
完成後可用啟動環境
```bash
conda activate pacbio16s
```
<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# 建立官方 workflow
下載 [PacBio 官方 workflow](https://github.com/pacificbiosciences/HiFi-16S-workflow)
```bash
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/setup_pacbio_workflow.sh
chmod +x setup_pacbio_workflow.sh
./setup_pacbio_workflow.sh
```
workflow預設放在
```bash
~/tools/HiFi-16S-workflow
```
<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# 建立官方資料庫
下載官方資料庫
```bash
conda activate pacbio16s
cd ~/tools/HiFi-16S-workflow
nextflow run main.nf --download_db
```
<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# 建立專案
## 基本專案資料夾建立
* `owner_name`： 輸入個人資料夾名
* `project_name`： 輸入專案資料夾名
* 需要帶入雙引號`"
* 在workspace區自動建立新專案，並且移動至專案資料夾目錄
* 重新分析已完成之專案會從NAS移動至workspace區，並且移動至專案資料夾目錄
```bash
prepare_project "owner_name" "project_name"
```

## [option1] fastq檔案上傳資料夾 
* 將fastq透過`File WINSCP`或是`Filezilla`工具上傳至專案資料夾

## [option2] 使用工具移動下機fastq資料
### Step-1. 確認fastq是在哪批`run`, ex: `r21201_20260820_071510`
```bash
## fastq檔案通常會放在 ##
/home/vega_output/r21201_20260820_071510/1_A01/hifi_reads/fastq
  ├── Sample001.hifi_reads.fastq.gz
  ├── Sample002.hifi_reads.fastq.gz
  ├── ...
  └── Sample150.hifi_reads.fastq.gz
```

### Step-2. 使用`fastq-import`工具來移動複製fastq檔案
* 工具使用可以整批run移動複製、依據清單複製
* `fastq-import --all "source_fasq_folder" "owner_name" "project_name"`
* `fastq-import --list "samplesID list file" "source_fasq_folder" "owner_name" "project_name"`

<details>
<summary><strong>移動整批run</strong></summary>
 
```bash
fastq-import --all \
  "/home/vega_output/<run_number>/1_A01/hifi_reads/fastq" \
  <project_owner> \
  <project_name>
```
</details>


<details>
<summary><strong>依照清單ID移動整批run</strong></summary>
        
* 需要提供SampleID清單的`samples.txt` 
* SampleID 不能有空格
```
# CRC samples
CRC001
CRC002
CRC003

# Additional samples
CRC017
CRC105
```

執行移動複製清單fastq   
```
fastq-import --list samples.txt \
  "/home/vega_output/<run_number>/1_A01/hifi_reads/fastq" \
  <project_owner> \
  <project_name>
```

</details>


## 基本專案資料結構
* raw_fastq/：原始 PacBio `.fastq.gz`
* samples.tsv：官方 workflow 的樣本輸入清單
* metadata.tsv：樣本分組與描述資料
* pacbio_results/：官方 workflow 
* logs/：Nextflow 執行紀錄
* work/：Nextflow 中間資料夾

```
project_name/
├─ raw_fastq/        << 自行建立
├─ shell_tools/      << 指令產出，存放需要執行的.sh
├─ samples.tsv       << 系統產出
├─ metadata.tsv      << 系統產出
├─ pacbio_results/   << 系統產出
├─ logs/             << 系統產出
└─ work/             << 系統產出
```

## Step1. 啟動環境
```bash
conda activate pacbio16s
```

## Step2. 確認所有 `.fastq.gz` 放入 `raw_fastq/`：
```bash
mkdir -p raw_fastq
mv *.fastq.gz raw_fastq/
```
```bash
ls raw_fastq/*.fastq.gz
```
```bash
# 範例格式，無需執行
m84036_230702_205216_s2.MAS16S_Fwd_01--MAS16S_Rev_13.hifi_reads.fastq.gz
m84036_230702_205216_s2.MAS16S_Fwd_01--MAS16S_Rev_25.hifi_reads.fastq.gz
m84036_230702_205216_s2.MAS16S_Fwd_01--MAS16S_Rev_37.hifi_reads.fastq.gz
```

## Step3. 下載執行檔
```bash
mkdir -p shell_tools
cd shell_tools
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/make_manifest_pacbio.sh
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/run_pacbio_workflow.sh
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/check_pacbio_sessions.sh
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/collect_pacbio_output.sh
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/repair_pacbio_links.sh
curl -O https://raw.githubusercontent.com/bing020815/FYLab/main/scripts/pacbio/export_pacbio_results.sh
chmod +x make_manifest_pacbio.sh run_pacbio_workflow.sh check_pacbio_sessions.sh collect_pacbio_output.sh repair_pacbio_links.sh export_pacbio_results.sh
cd ..
```

## Step4. 建立sample和metadata檔案
```bash
./shell_tools/make_manifest_pacbio.sh .
```

## Step5. 檢查`sample.tsv`檔案
```bash
cat samples.tsv
```
```bash
# 範例格式，無需執行
sample-id   absolute-filepath
sample1 /home/adprc/user/pacbio_run_YYYYMMDD/raw_fastq/sample1.fastq.gz
sample2 /home/adprc/user/pacbio_run_YYYYMMDD/raw_fastq/sample2.fastq.gz
```

## Step6. 檢查`metadata.tsv`檔案
```bash
cat metadata.tsv
```
```bash
# 範例格式，無需執行
sample_name condition
sample1 Control
sample2 Treatment
```
* condition 官方也把它設成 HTML report 裡會拿來做不同群組的區分
* condition 預設為 `Unknown`，若後續需要正式分組分析，需再手動修改。

<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# 官方nextflow
[PacBio 官方 nextflow ](https://github.com/pacificbiosciences/HiFi-16S-workflow)流程概念包含:
* 目前版本: `Nextflow version 25.10.4`

0. 內層分析環境建立
1. Cutadapt primer trimming 與方向統一
2. 初始 FASTQ QC
3. samples.tsv 與 metadata.tsv
4. QIIME 2 import / demux summarize
5. DADA2 denoise 生成 ASV
6. ASV merge / filter / QC
    * `dada2-ccs_table_filtered.qza`：ASV abundance table，可轉換為 `otu_table.tsv`
    * `dada2-ccs_rep_filtered.qza`：ASV representative sequences，可匯出為 `rep-seqs.fasta` or `dna-sequences.fasta`
7. Phylogeny / Rarefaction / Diversity
    * `mafft_alignment.qza`：Multiple sequence alignment
    * `mafft_alignment_masked.qz`a：Masked multiple sequence alignment
    * `phylotree_mafft_rooted.qza`：Rooted phylogenetic tree
    * `phylotree_mafft_rooted.nwk`：Rooted phylogenetic tree（Newick format），對應 `rooted_tree.nwk`
    * `phylotree_mafft_unrooted.qza`：Unrooted phylogenetic tree，可匯出為 `unrooted_tree.nwk`
    * `core-metrics-diversity/`：Alpha diversity 與 Beta diversity 分析結果
    * `alpha-rarefaction-curves.qzv`：Alpha rarefaction curves
8. Taxonomy classification
    * dada2_assignTax = Naive Bayes
        * `best_taxonomy.tsv`：整合 taxonomy 分類結果
        * `best_taxonomy_withDB.tsv`：包含分類資料庫來源的 taxonomy
        * `best_tax_merged_freq_tax.tsv`：ASV abundance 與 taxonomy 整合表
        * `best_tax.qza`：QIIME 2 taxonomy artifact
        * `feature-table-tax.biom`：包含 taxonomy 資訊的 BIOM abundance table
    * class_tax = VSEARCH
        * `taxonomy.vsearch.qza`：QIIME 2 taxonomy artifact
        * `vsearch_merged_freq_tax.tsv`：ASV abundance 與 taxonomy 整合表
        * `feature-table-tax_vsearch.biom`：包含 taxonomy 資訊的 BIOM abundance table
        * `taxonomy_barplot_vsearch.qzv`：Taxonomy barplot
9. Export BIOM
10. Barplot / Report

Citation [QIIME 2]:
```
Bolyen E, Rideout JR, Dillon MR, et al. Reproducible, interactive, scalable and extensible microbiome data science using QIIME 2. Nature Biotechnology. 2019;37:852–857. DOI: 10.1038/s41587-019-0209-9
        
        
        
        .
```

Citation [DADA2]:
```
Callahan BJ, McMurdie PJ, Rosen MJ, Han AW, Johnson AJA, Holmes SP. DADA2: High-resolution sample inference from Illumina amplicon data. Nature Methods. 2016;13:581–583. DOI: 10.1038/nmeth.3869
        
        
        
        .
```

Citation [Cutadapt]:
```
Martin M. Cutadapt removes adapter sequences from high-throughput sequencing reads. EMBnet.journal. 2011;17(1):10–12. DOI: 10.14806/ej.17.1.200
        
        
        
        .
```

Citation [SeqKit]:
```
Shen W, Le S, Li Y, Hu F. SeqKit: A Cross-Platform and Ultrafast Toolkit for FASTA/Q File Manipulation. PLoS ONE. 2016;11(10):e0163962. DOI: 10.1371/journal.pone.0163962
        
        
        
        .
```

## Step1. 啟動執行 workflow
* `CPU` 可調整
* 需要前景除錯資訊可改:`RUN_IN_TMUX=false CPU=8 ./shell_tools/run_pacbio_workflow.sh .`
* 需要補充官方 workflow 參數:
    + 已先修過 primer: `EXTRA_ARGS="--skip_primer_trim" CPU=8 ./shell_tools/run_pacbio_workflow.sh .`
    + 預設 primer: `EXTRA_ARGS="--front_p AGRGTTYGATYMTGGCTCAG --adapter_p AAGTCGTAACAAGGTARCY" CPU=8 ./shell_tools/run_pacbio_workflow.sh .`
    + 預設 filter 條件: `EXTRA_ARGS="--filterQ 20 --min_len 1000 --max_len 1600 --max_ee 2" CPU=8 ./shell_tools/run_pacbio_workflow.sh .`
```bash
EXTRA_ARGS="--filterQ 20 --min_len 1000 --max_len 1600 --max_ee 2" CPU=8 ./shell_tools/run_pacbio_workflow.sh .
```

腳本預設會使用 tmux 建立背景 session，以避免遠端斷線導致任務中止。
預設 session 命名規則：
```bash
# 範例格式，無需執行
pacbio_<yyyymmdd_HHMMSS>
```
使用 `run_pacbio_workflow.sh` 預設 tmux 模式時，
tmux 的主要用途是讓長時間任務在遠端斷線後仍持續執行。
workflow 輸出會導向：
- logs/nextflow.stdout.log 日誌
- logs/nextflow.stderr.log 監看與除錯

查看session進度狀態
* 簡短狀態進度可加: `MODE=brief`
* 已結束的session則不會被列出
``` bash
./shell_tools/check_pacbio_sessions.sh
```

查看workflow任務結論狀態
```
cat logs/run_pacbio.status
```

<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# Taxonomy 檔案資料整理
PacBio workflow 完成後，可依需求選擇兩種整理模式：
1. `MODE=official`
   - 沿用 Nextflow workflow 的官方資料庫分類結果
   - 會將官方 taxonomy 整理成專案根目錄的 `taxonomy.tsv`
2. `MODE=fylab`
   - 只整理 DADA2 產生的核心中間產物(`table.qza` [豐度矩陣], `rep-seqs.qza` [代表序列], `stats.qza` [QC資料])
   - 官方 taxonomy 僅保留為參考檔
   - 後續 taxonomy classification 由 FYLab 自訂分類器處理
  
兩種模式都會產生 `taxonomy_source.txt`，用於標記 taxonomy 來源。

## Step1. 執行資料整理執行檔
* `pacbio_results/dada2/dada2-ccs_table_filtered.qza` -> `table.qza`
* `pacbio_results/dada2/dada2-ccs_rep_filtered.qza` -> `rep-seqs.qza`
* `best_taxonomy_withDB.tsv` -> `taxonomy_nextflow_reference.tsv`,
* `best_tax_merged_freq_tax.tsv` -> `taxonomy_nextflow_merged_reference.tsv`

<details>
<summary><strong>使用官方分類模型結果</strong></summary>

1-1. 走`專案跟目錄`流程:
* 用官方的 Naive Bayes classifier 分類結果接續後面的 Downstream Analysis
* Naive-Bayes classifier 來做分類會同時使用 3 個資料庫: GreenGenes2、GTDB、Silva
* 優先順序是 GG2 → GTDB → Silva
* 先嘗試做 species level，如果不行再做 genus level
```bash
MODE=official ./shell_tools/collect_pacbio_output.sh .
```

1-2. 走`pacbio_results/fylab_exported`流程:
* 用官方的 Naive Bayes classifier 分類結果接續後面的 Downstream Analysis
* 只有要做到`otu.tsv``taxonomy.tsv`、`taxonomy_withDB.tsv`、`merged_freq_tax.tsv`、`rep-seqs.fasta`、`rooted_tree.nwk`、`unrooted_tree.nwk`
```bash
./shell_tools/export_pacbio_results.sh .
```

2. 遇到無法下載`pacbio_results`:
* 專案根目錄執行
```bash
./shell_tools/repair_pacbio_links.sh
```
</details>

<details>
<summary><strong>使用 FYLab 自訂分類模型模式</strong></summary>

* 接續應用 Lab 客製化 Database 分類器和後面的 Downstream Analysis
```bash
MODE=fylab ./shell_tools/collect_pacbio_output.sh .
```
</details>

<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

# 接續模型分類流程

[接續回到主要共同步驟](../README.md)

<p align="center"><a href="#PacBio-HiFi-16S-pre-upstream-SOP">Top</a></p>

