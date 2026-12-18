#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# PICRUSt functional post-processing
#
# Sequential:
#   1. KO descriptions
#   2. EC descriptions
#   3. KEGG pathway abundance
#   4. KEGG pathway descriptions
#   5. KEGG pathway contribution
#   6. MetaCyc pathway abundance
#   7. MetaCyc pathway descriptions
#   8. MetaCyc pathway contribution
#
# Supported environments:
#   picrust2   (v2.5.2, oldIMG)
#   picrust2sc (v2.6.2, SC)
#
# Output:
#   picrust/<method>/<input_mode>/
#     KO_metagenome_out/
#     EC_metagenome_out/
#     KEGG_pathways_out/
#     MetaCyc_pathways_out/
#       path_abun_unstrat.tsv.gz
#       path_abun_unstrat_descrip.tsv.gz
#       path_abun_contrib.tsv.gz
#       metacyc_provenance.txt
#
# Usage:
#   ./shell_tools/run_picrust_functional.sh \
#       --input dehost \
#       --cores 4
#   ./shell_tools/run_picrust_functional.sh --input raw --cores 8
# ============================================================


# ============================================================
# Default settings
# ============================================================

PROJECT_DIR="."
INPUT_MODE=""
CORES=2


# ============================================================
# Usage
# ============================================================

usage() {
    cat <<'EOF'
Usage: ./shell_tools/run_picrust_functional.sh --input raw|dehost [--cores N] [--project-dir DIR]
Default: --cores 2 --project-dir .
EOF
}


# ============================================================
# Parse arguments
# ============================================================

while [[ $# -gt 0 ]]; do
    case "$1" in
        --input|--cores|--project-dir)
            if [[ $# -lt 2 ]]; then echo "[ERROR] $1 requires a value"; exit 1; fi
            case "$1" in
                --input) INPUT_MODE="$2" ;;
                --cores) CORES="$2" ;;
                --project-dir) PROJECT_DIR="$2" ;;
            esac
            shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Unknown option: $1"; usage; exit 1 ;;
    esac
done


# ============================================================
# Validate arguments
# ============================================================

case "$INPUT_MODE" in raw|dehost) ;; *) echo '[ERROR] --input raw|dehost is required'; exit 1 ;; esac
[[ "$CORES" =~ ^[1-9][0-9]*$ ]] || { echo '[ERROR] --cores must be a positive integer'; exit 1; }


# ============================================================
# Detect Conda environment
# ============================================================

CURRENT_ENV="${CONDA_DEFAULT_ENV:-}"
case "$CURRENT_ENV" in
    picrust2|picrust2sc) METHOD="$CURRENT_ENV" ;;
    *) echo '[ERROR] Activate picrust2 or picrust2sc'; exit 1 ;;
esac


# ============================================================
# Project paths
# ============================================================

PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"
RUN_IN_TMUX="$PROJECT_DIR/shell_tools/run_in_tmux.sh"
PICRUST_OUT="$PROJECT_DIR/picrust/$METHOD/$INPUT_MODE"
PROVENANCE="$PICRUST_OUT/provenance.txt"
KO_DIR="$PICRUST_OUT/KO_metagenome_out"
EC_DIR="$PICRUST_OUT/EC_metagenome_out"
KEGG_DIR="$PICRUST_OUT/KEGG_pathways_out"
METACYC_DIR="$PICRUST_OUT/MetaCyc_pathways_out"
TEMP_DIR="$PICRUST_OUT/intermediate/functional"
STAGE_FILE="$PICRUST_OUT/functional_status.txt"


# ============================================================
# Main input files
# ============================================================

KO_UNSTRAT="$KO_DIR/pred_metagenome_unstrat.tsv.gz"
KO_CONTRIB="$KO_DIR/pred_metagenome_contrib.tsv.gz"
EC_UNSTRAT="$EC_DIR/pred_metagenome_unstrat.tsv.gz"
EC_CONTRIB="$EC_DIR/pred_metagenome_contrib.tsv.gz"


# ============================================================
# Final description outputs
# ============================================================

KO_DESC_OUT="$KO_DIR/pred_metagenome_unstrat_descrip.tsv.gz"
EC_DESC_OUT="$EC_DIR/pred_metagenome_unstrat_descrip.tsv.gz"


# ============================================================
# Temporary files and version-specific adapters
# ============================================================

KO_DESC_TMP="$TEMP_DIR/KO_description_raw.tsv.gz"
EC_DESC_TMP="$TEMP_DIR/EC_description_raw.tsv.gz"
SC_EC_DESC_INPUT="$TEMP_DIR/EC_for_description.tsv.gz"
SC_KO_KEGG_INPUT="$TEMP_DIR/KO_for_KEGG.tsv.gz"
SC_KO_KEGG_CONTRIB_INPUT="$TEMP_DIR/KO_contrib_for_KEGG.tsv.gz"
EC_DESC_INPUT="$EC_UNSTRAT"
KO_KEGG_INPUT="$KO_UNSTRAT"
KO_KEGG_CONTRIB_INPUT="$KO_CONTRIB"
METACYC_CONTRIB_INPUT="$EC_CONTRIB"
if [[ "$METHOD" == picrust2sc ]]; then
    EC_DESC_INPUT="$SC_EC_DESC_INPUT"
    KO_KEGG_INPUT="$SC_KO_KEGG_INPUT"
    KO_KEGG_CONTRIB_INPUT="$SC_KO_KEGG_CONTRIB_INPUT"
    METACYC_CONTRIB_INPUT="$TEMP_DIR/EC_contrib_for_MetaCyc.tsv.gz"
fi


# ============================================================
# Validate provenance
# ============================================================

# Preserve provenance checks.
[[ -f "$PROVENANCE" ]] || { echo "[ERROR] provenance.txt not found: $PROVENANCE"; exit 1; }
provenance_method="$(grep '^method=' "$PROVENANCE" | head -n 1 | cut -d= -f2- || true)"
provenance_input="$(grep '^input_mode=' "$PROVENANCE" | head -n 1 | cut -d= -f2- || true)"
[[ "$provenance_method" == "$METHOD" ]] || { echo '[ERROR] Provenance method mismatch'; exit 1; }
[[ "$provenance_input" == "$INPUT_MODE" ]] || { echo '[ERROR] Provenance input_mode mismatch'; exit 1; }


# ============================================================
# Prepare directories
# ============================================================

mkdir -p "$TEMP_DIR" "$KEGG_DIR" "$METACYC_DIR"


# ============================================================
# PICRUSt package resources
# ============================================================

PICRUST_PKG_DIR="$(python -c 'import picrust2, os; print(os.path.dirname(picrust2.__file__))')"
MAP_DIR="$PICRUST_PKG_DIR/default_files/pathway_mapfiles"
DESC_DIR="$PICRUST_PKG_DIR/default_files/description_mapfiles"
KEGG_MAP="$MAP_DIR/KEGG_pathways_to_KO.tsv"
KEGG_DESC="$DESC_DIR/KEGG_pathways_info.tsv.gz"


# ============================================================
# MetaCyc mapping resources
# ============================================================

case "$METHOD" in
    picrust2)
        METACYC_MAP="$MAP_DIR/metacyc_path2rxn_struc_filt_pro.txt"
        METACYC_REGROUP="$MAP_DIR/ec_level4_to_metacyc_rxn.tsv"
        METACYC_DESC="$DESC_DIR/metacyc_pathways_info.txt.gz" ;;
    picrust2sc)
        METACYC_MAP="$MAP_DIR/metacyc_pathways_structured_filtered_v24.txt"
        METACYC_REGROUP="$MAP_DIR/ec_level4_to_metacyc_rxn_new.tsv"
        METACYC_DESC="$DESC_DIR/metacyc-pwy_name.txt.gz" ;;
esac


# ============================================================
# Validate required files and commands
# ============================================================

[[ -x "$RUN_IN_TMUX" ]] || { echo "[ERROR] Missing executable: $RUN_IN_TMUX"; exit 1; }
for f in "$KO_UNSTRAT" "$KO_CONTRIB" "$EC_UNSTRAT" "$EC_CONTRIB" "$KEGG_MAP" "$KEGG_DESC" "$METACYC_MAP" "$METACYC_REGROUP" "$METACYC_DESC"; do
    [[ -f "$f" ]] || { echo "[ERROR] Required file not found: $f"; exit 1; }
done
for cmd in add_descriptions.py pathway_pipeline.py zcat gzip awk; do
    command -v "$cmd" >/dev/null || { echo "[ERROR] Required command not found: $cmd"; exit 1; }
done


# ============================================================
# Initialize stage tracking
# ============================================================

printf '%s\n' QUEUED > "$STAGE_FILE"


# ============================================================
# Build tmux command
# ============================================================

# Quote variables for the generated tmux command, including paths with spaces.
CMD='set -euo pipefail'
for var in METHOD CORES STAGE_FILE KO_UNSTRAT KO_CONTRIB EC_UNSTRAT EC_CONTRIB KO_DESC_OUT EC_DESC_OUT KO_DESC_TMP EC_DESC_TMP SC_EC_DESC_INPUT SC_KO_KEGG_INPUT SC_KO_KEGG_CONTRIB_INPUT EC_DESC_INPUT KO_KEGG_INPUT KO_KEGG_CONTRIB_INPUT METACYC_CONTRIB_INPUT KEGG_DIR KEGG_MAP KEGG_DESC METACYC_DIR METACYC_MAP METACYC_REGROUP METACYC_DESC TEMP_DIR; do
    printf -v assignment '%s=%q' "$var" "${!var}"
    CMD+=$'\n'"$assignment"
done
CMD+=$'\n'"$(cat <<'WORKER'


# ============================================================
# Worker stage tracking
# ============================================================

update_stage() {
    printf '%s\n' "$1" > "$STAGE_FILE"
    printf '\n============================================================\n%s\n============================================================\n' "$1"
}
# Strip prefixes only from the identifier column, preserving the header.
adapt() {
    zcat "$1" | awk -v col="$3" -v prefix="$4" 'BEGIN {FS=OFS="\t"} NR>1 {sub("^" prefix,"",$col)} {print}' | gzip > "$2"
}
# Prepare SC adapters without modifying original metagenome tables.
# EC:1.1.1.1 -> 1.1.1.1; ko:K00001 -> K00001 (column 1).
if [[ "$METHOD" == picrust2sc ]]; then
    update_stage 'Preparing SC EC description adapter'
    adapt "$EC_UNSTRAT" "$SC_EC_DESC_INPUT" 1 EC:
    update_stage 'Preparing SC KO adapter for KEGG abundance'
    adapt "$KO_UNSTRAT" "$SC_KO_KEGG_INPUT" 1 ko:
fi


# ============================================================
# Stage 1: KO descriptions
# Annotate original KO IDs; normalize final IDs by removing ko:.
# ============================================================

update_stage '1/8 KO descriptions'
rm -f "$KO_DESC_TMP" "$KO_DESC_OUT"
add_descriptions.py -i "$KO_UNSTRAT" -m KO -o "$KO_DESC_TMP"
adapt "$KO_DESC_TMP" "$KO_DESC_OUT" 1 ko:


# ============================================================
# Stage 2: EC descriptions
# Use the SC adapter where required; normalize final EC IDs to bare EC numbers.
# ============================================================

update_stage '2/8 EC descriptions'
rm -f "$EC_DESC_TMP" "$EC_DESC_OUT"
add_descriptions.py -i "$EC_DESC_INPUT" -m EC -o "$EC_DESC_TMP"
adapt "$EC_DESC_TMP" "$EC_DESC_OUT" 1 EC:


# ============================================================
# Stage 3: KEGG pathway abundance
# KO IDs map directly to KEGG pathways; disable reaction regrouping.
# ============================================================

update_stage '3/8 KEGG pathway abundance'
rm -f "$KEGG_DIR/path_abun_unstrat.tsv.gz" "$KEGG_DIR/path_abun_unstrat_descrip.tsv.gz"
pathway_pipeline.py --input "$KO_KEGG_INPUT" --out_dir "$KEGG_DIR" --no_regroup --map "$KEGG_MAP" --processes "$CORES"


# ============================================================
# Stage 4: KEGG pathway descriptions
# Use the existing KEGG description map.
# ============================================================

update_stage '4/8 KEGG pathway descriptions'
add_descriptions.py -i "$KEGG_DIR/path_abun_unstrat.tsv.gz" --custom_map_table "$KEGG_DESC" -o "$KEGG_DIR/path_abun_unstrat_descrip.tsv.gz"


# ============================================================
# Stage 5: KEGG pathway contribution
# Contribution columns: sample (1), function (2), taxon (3).
# SC adapter removes ko: from column 2 only.
# ============================================================

update_stage '5/8 KEGG pathway contribution'
if [[ "$METHOD" == picrust2sc ]]; then
    update_stage '5/8 Preparing SC KO contribution adapter'
    adapt "$KO_CONTRIB" "$SC_KO_KEGG_CONTRIB_INPUT" 2 ko:
fi
update_stage '5/8 KEGG pathway contribution'
rm -f "$KEGG_DIR/path_abun_contrib.tsv.gz"
pathway_pipeline.py --input "$KO_KEGG_CONTRIB_INPUT" --out_dir "$KEGG_DIR" --no_regroup --map "$KEGG_MAP" --processes "$CORES"
# MetaCyc: use a fresh staging directory; publish only after all three outputs exist.
METACYC_WORK="$(mktemp -d "$TEMP_DIR/metacyc.XXXXXXXX")"
trap 'rm -rf -- "$METACYC_WORK"' EXIT


# ============================================================
# Stage 6: MetaCyc pathway abundance
# EC -> MetaCyc reactions -> structured pathways.
# Legacy uses EC: IDs; SC uses bare EC IDs via the existing EC adapter.
# Keep MinPath and gap filling at their native defaults.
# ============================================================

update_stage '6/8 MetaCyc pathway abundance'
pathway_pipeline.py --input "$EC_DESC_INPUT" --out_dir "$METACYC_WORK/abundance" --map "$METACYC_MAP" --regroup_map "$METACYC_REGROUP" --processes "$CORES"


# ============================================================
# Stage 7: MetaCyc pathway descriptions
# Use the description map paired with the selected database generation.
# ============================================================

update_stage '7/8 MetaCyc pathway descriptions'
add_descriptions.py -i "$METACYC_WORK/abundance/path_abun_unstrat.tsv.gz" --custom_map_table "$METACYC_DESC" -o "$METACYC_WORK/abundance/path_abun_unstrat_descrip.tsv.gz"


# ============================================================
# Stage 8: MetaCyc pathway contribution
# SC adapter removes EC: from function column 2 only.
# Report community-wide pathway contributions, not per-genome pathway inference.
# ============================================================

update_stage '8/8 MetaCyc pathway contribution'
if [[ "$METHOD" == picrust2sc ]]; then
    adapt "$EC_CONTRIB" "$METACYC_CONTRIB_INPUT" 2 EC:
fi
# Separate output prevents the stratified run overwriting community abundance.
pathway_pipeline.py --input "$METACYC_CONTRIB_INPUT" --out_dir "$METACYC_WORK/contribution" --map "$METACYC_MAP" --regroup_map "$METACYC_REGROUP" --processes "$CORES"


# ============================================================
# Validate and publish MetaCyc outputs
# Check all three gzip files before moving them to the final output directory.
# ============================================================

for f in "$METACYC_WORK/abundance/path_abun_unstrat.tsv.gz" "$METACYC_WORK/abundance/path_abun_unstrat_descrip.tsv.gz" "$METACYC_WORK/contribution/path_abun_contrib.tsv.gz"; do
    test -s "$f"
    gzip -t "$f"
done
mv "$METACYC_WORK/abundance/path_abun_unstrat.tsv.gz" "$METACYC_WORK/abundance/path_abun_unstrat_descrip.tsv.gz" "$METACYC_WORK/contribution/path_abun_contrib.tsv.gz" "$METACYC_DIR/"
printf 'method=%s\nregroup_map=%s\npathway_map=%s\ndescription_map=%s\n' "$METHOD" "$METACYC_REGROUP" "$METACYC_MAP" "$METACYC_DESC" > "$METACYC_DIR/metacyc_provenance.txt"


# ============================================================
# Complete
# ============================================================

update_stage COMPLETED
echo 'PICRUSt functional workflow completed'
WORKER
)"
# Validate the generated worker before submitting.


# ============================================================
# Validate generated worker
# ============================================================

bash -n <<< "$CMD"


# ============================================================
# Summary before tmux submission
# ============================================================

printf '[INFO] Environment: %s\n[INFO] Input mode: %s\n[INFO] KEGG output: %s\n[INFO] MetaCyc output: %s\n[INFO] MetaCyc map: %s\n[INFO] MetaCyc EC map: %s\n[INFO] MetaCyc description map: %s\n[INFO] Cores: %s\n' "$CURRENT_ENV" "$INPUT_MODE" "$KEGG_DIR" "$METACYC_DIR" "$METACYC_MAP" "$METACYC_REGROUP" "$METACYC_DESC" "$CORES"


# ============================================================
# Submit
# ============================================================

JOB_TYPE=picrust_functional PROJECT_DIR="$PROJECT_DIR" JOB_NAME="${INPUT_MODE}_${METHOD}_functional" STAGE_FILE="$STAGE_FILE" CMD="$CMD" "$RUN_IN_TMUX"
echo 'Functional job submitted'
echo 'MODE=latest JOB_TYPE=picrust_functional ./shell_tools/check_tmux_jobs.sh'
