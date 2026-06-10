#!/usr/bin/env bash
#
# RAD-seq demultiplexing, QC, trimming, mapping, and SNP calling
# for Oenothera harringtonii (or any reference supplied via -r).
#
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: run_OhSNPcalling.sh [OPTIONS]

Run the full RAD-seq pipeline, or individual stages with --only-* flags.

Required for mapping and SNP calling:
  -r, --reference PATH        Reference genome FASTA

General:
  -d, --work-dir PATH         Working directory (default: current directory)
  -t, --threads N             Thread count (default: 1)
      --tmp-dir PATH          Java temporary directory (default: WORK_DIR/tmp)
  -h, --help                  Show this help message

Tool paths (override with environment variables if preferred):
  -j, --picard-jar PATH       Picard JAR (default: $PICARD_JAR)
  -g, --gatk-jar PATH         GATK JAR (default: $GATK_JAR)
      --trimmomatic-jar PATH  Trimmomatic JAR (default: $TRIMMOMATIC_JAR)
      --trimmomatic-adapters PATH
                              Trimmomatic adapter FASTA (default: $TRIMMOMATIC_ADAPTERS)

Demultiplexing (process_radtags):
      --raw-r1 PATH           Raw read 1 FASTQ
      --raw-r2 PATH           Raw read 2 FASTQ
      --barcodes PATH         Barcodes file for process_radtags
      --demux-dir PATH        Demultiplex output directory (default: demux1)
      --reads-dir PATH        Directory with sample FASTQs/BAMs (default: . or demux dir)
      --adapter-1 SEQ         Read 1 adapter sequence for process_radtags
                              (default: Illumina P5; override with $ADAPTER_1)
      --adapter-2 SEQ         Read 2 adapter sequence for process_radtags
                              (default: Illumina P7; override with $ADAPTER_2)

Read groups (Picard AddOrReplaceReadGroups):
      --rg-center NAME        RGCN value (default: lab)
      --rg-platform NAME      RGPL value (default: ILLUMINA)
      --rg-platform-unit NAME RGPU value (default: run)

Pipeline control:
      --skip-demux            Skip demultiplexing
      --skip-qc               Skip FastQC and MultiQC
      --skip-trim             Skip Trimmomatic
      --skip-index            Skip reference indexing (BWA, samtools, Picard dict)
      --only-demux            Run demultiplexing only
      --only-qc               Run QC only
      --only-trim             Run trimming only
      --only-map              Run mapping and BAM processing only
      --only-snp              Run SNP calling only

Examples:
  # Full pipeline
  ./run_OhSNPcalling.sh -d /path/to/run -t 8 -r /path/to/ref.fasta \
      --raw-r1 B_1_R1.fastq --raw-r2 B_1_R2.fastq \
      --barcodes barcodes/revbarcode_ver2.txt \
      --picard-jar /path/to/picard.jar \
      --gatk-jar /path/to/gatk.jar \
      --trimmomatic-jar /path/to/trimmomatic.jar \
      --trimmomatic-adapters /path/to/TruSeq3-PE.fa

  # Mapping and SNP calling on already-trimmed reads
  ./run_OhSNPcalling.sh -d /path/to/run -t 8 -r /path/to/ref.fasta \
      --skip-demux --skip-qc --skip-trim \
      --picard-jar /path/to/picard.jar \
      --gatk-jar /path/to/gatk.jar
EOF
}

die() {
    echo "Error: $*" >&2
    exit 1
}

enter_reads_dir() {
    if [[ "$READS_DIR" != "." ]]; then
        cd "$WORK_DIR/$READS_DIR"
    fi
}

require_file() {
    [[ -f "$1" ]] || die "File not found: $1"
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

WORK_DIR="."
THREADS=1
REFERENCE=""
PICARD_JAR="${PICARD_JAR:-}"
GATK_JAR="${GATK_JAR:-}"
TRIMMOMATIC_JAR="${TRIMMOMATIC_JAR:-}"
TRIMMOMATIC_ADAPTERS="${TRIMMOMATIC_ADAPTERS:-}"
TMP_DIR=""
RAW_R1=""
RAW_R2=""
BARCODES=""
DEMUX_DIR="demux1"
READS_DIR_ARG=""
ADAPTER_1="${ADAPTER_1:-ACACTCTTTCCCTACACGACGCTCTTCCGATCT}"
ADAPTER_2="${ADAPTER_2:-GTGACTGGAGTTCAGACGTGTGCTCTTCCGATCT}"
RG_CENTER="lab"
RG_PLATFORM="ILLUMINA"
RG_PLATFORM_UNIT="run"

SKIP_DEMUX=0
SKIP_QC=0
SKIP_TRIM=0
SKIP_INDEX=0
ONLY_DEMUX=0
ONLY_QC=0
ONLY_TRIM=0
ONLY_MAP=0
ONLY_SNP=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--work-dir) WORK_DIR="$2"; shift 2 ;;
        -t|--threads) THREADS="$2"; shift 2 ;;
        -r|--reference) REFERENCE="$2"; shift 2 ;;
        -j|--picard-jar) PICARD_JAR="$2"; shift 2 ;;
        -g|--gatk-jar) GATK_JAR="$2"; shift 2 ;;
        --trimmomatic-jar) TRIMMOMATIC_JAR="$2"; shift 2 ;;
        --trimmomatic-adapters) TRIMMOMATIC_ADAPTERS="$2"; shift 2 ;;
        --tmp-dir) TMP_DIR="$2"; shift 2 ;;
        --raw-r1) RAW_R1="$2"; shift 2 ;;
        --raw-r2) RAW_R2="$2"; shift 2 ;;
        --barcodes) BARCODES="$2"; shift 2 ;;
        --demux-dir) DEMUX_DIR="$2"; shift 2 ;;
        --reads-dir) READS_DIR_ARG="$2"; shift 2 ;;
        --adapter-1) ADAPTER_1="$2"; shift 2 ;;
        --adapter-2) ADAPTER_2="$2"; shift 2 ;;
        --rg-center) RG_CENTER="$2"; shift 2 ;;
        --rg-platform) RG_PLATFORM="$2"; shift 2 ;;
        --rg-platform-unit) RG_PLATFORM_UNIT="$2"; shift 2 ;;
        --skip-demux) SKIP_DEMUX=1; shift ;;
        --skip-qc) SKIP_QC=1; shift ;;
        --skip-trim) SKIP_TRIM=1; shift ;;
        --skip-index) SKIP_INDEX=1; shift ;;
        --only-demux) ONLY_DEMUX=1; shift ;;
        --only-qc) ONLY_QC=1; shift ;;
        --only-trim) ONLY_TRIM=1; shift ;;
        --only-map) ONLY_MAP=1; shift ;;
        --only-snp) ONLY_SNP=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1 (use --help for usage)" ;;
    esac
done

only_count=$((ONLY_DEMUX + ONLY_QC + ONLY_TRIM + ONLY_MAP + ONLY_SNP))
if (( only_count > 1 )); then
    die "Choose at most one --only-* flag"
fi

RUN_DEMUX=$(( ONLY_DEMUX || (only_count == 0 && !SKIP_DEMUX) ))
RUN_QC=$(( ONLY_QC || (only_count == 0 && !SKIP_QC) ))
RUN_TRIM=$(( ONLY_TRIM || (only_count == 0 && !SKIP_TRIM) ))
RUN_MAP=$(( ONLY_MAP || (only_count == 0) ))
RUN_SNP=$(( ONLY_SNP || (only_count == 0) ))

# Directory containing sample FASTQs for trim/QC/map stages.
READS_DIR="${READS_DIR_ARG:-.}"

if (( RUN_MAP || RUN_SNP )); then
    [[ -n "$REFERENCE" ]] || die "Reference FASTA is required (-r/--reference)"
    require_file "$REFERENCE"
fi

if (( RUN_SNP )); then
    [[ -n "$PICARD_JAR" ]] || die "Picard JAR is required for SNP calling (-j/--picard-jar or PICARD_JAR)"
    [[ -n "$GATK_JAR" ]] || die "GATK JAR is required for SNP calling (-g/--gatk-jar or GATK_JAR)"
    require_file "$PICARD_JAR"
    require_file "$GATK_JAR"
fi

if (( RUN_TRIM )); then
    [[ -n "$TRIMMOMATIC_JAR" ]] || die "Trimmomatic JAR is required for trimming (--trimmomatic-jar or TRIMMOMATIC_JAR)"
    [[ -n "$TRIMMOMATIC_ADAPTERS" ]] || die "Trimmomatic adapters are required for trimming (--trimmomatic-adapters or TRIMMOMATIC_ADAPTERS)"
    require_file "$TRIMMOMATIC_JAR"
    require_file "$TRIMMOMATIC_ADAPTERS"
fi

mkdir -p "$WORK_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
cd "$WORK_DIR"

if [[ -z "$TMP_DIR" ]]; then
    TMP_DIR="$WORK_DIR/tmp"
fi
mkdir -p "$TMP_DIR"

java_tmp=( -Djava.io.tmpdir="$TMP_DIR" )

run_demux() {
    require_cmd process_radtags
    [[ -n "$RAW_R1" && -n "$RAW_R2" && -n "$BARCODES" ]] || \
        die "Demultiplexing requires --raw-r1, --raw-r2, and --barcodes"

    require_file "$RAW_R1"
    require_file "$RAW_R2"
    require_file "$BARCODES"

    echo "==> Demultiplexing reads with process_radtags"
    process_radtags \
        -1 "$RAW_R1" \
        -2 "$RAW_R2" \
        -i fastq \
        -b "$BARCODES" \
        -o "$DEMUX_DIR/" \
        --inline_null \
        --renz_1 ecoRI \
        --renz_2 mspI \
        --adapter_1 "$ADAPTER_1" \
        --adapter_2 "$ADAPTER_2" \
        --adapter_mm 2 \
        -r -c -q \
        -t 100 -s 10 \
        --threads "$THREADS"
}

run_qc() {
    local target_dir="$1"
    require_cmd fastqc
    require_cmd multiqc

    echo "==> Running FastQC in $target_dir"
    shopt -s nullglob
    local fastq_files=( "$target_dir"/*.fastq )
    shopt -u nullglob

    if (( ${#fastq_files[@]} == 0 )); then
        die "No FASTQ files found for QC in $target_dir"
    fi

    fastqc -t "$THREADS" "${fastq_files[@]}"
    multiqc "$target_dir" -o "$target_dir/multiqc_report"
}

run_trim() {
    require_cmd java

    enter_reads_dir
    echo "==> Trimming reads with Trimmomatic in $(pwd)"

    shopt -s nullglob
    local r1_files=( *_R1_other.fastq )
    shopt -u nullglob

    if (( ${#r1_files[@]} == 0 )); then
        die "No *_R1_other.fastq files found for trimming in $(pwd)"
    fi

    local file file2 out1 out2 unpaired1 unpaired2
    for file in "${r1_files[@]}"; do
        file2="${file/_R1_/_R2_}"
        out1="${file%.fastq}_cln.fastq"
        out2="${file2%.fastq}_cln.fastq"
        unpaired1="${file%.fastq}_cln_unpaired.fastq"
        unpaired2="${file2%.fastq}_cln_unpaired.fastq"

        require_file "$file2"
        java -jar "$TRIMMOMATIC_JAR" PE \
            "$file" "$file2" \
            "$out1" "$unpaired1" "$out2" "$unpaired2" \
            "ILLUMINACLIP:${TRIMMOMATIC_ADAPTERS}:2:30:10" \
            LEADING:5 TRAILING:5 SLIDINGWINDOW:4:15 MINLEN:50
    done
}

prepare_reference() {
    require_cmd bwa
    require_cmd samtools
    require_cmd java

    local ref_base="${REFERENCE%.fasta}"
    ref_base="${ref_base%.fa}"

    if (( ! SKIP_INDEX )); then
        echo "==> Indexing reference: $REFERENCE"
        if [[ ! -f "${REFERENCE}.bwt" ]]; then
            bwa index "$REFERENCE"
        fi
        if [[ ! -f "${REFERENCE}.fai" ]]; then
            samtools faidx "$REFERENCE"
        fi
        if [[ ! -f "${ref_base}.dict" ]]; then
            java -jar "$PICARD_JAR" CreateSequenceDictionary \
                "REFERENCE=$REFERENCE" \
                "OUTPUT=${ref_base}.dict"
        fi
    else
        echo "==> Skipping reference indexing"
    fi
}

run_mapping() {
    prepare_reference

    enter_reads_dir
    echo "==> Mapping cleaned reads with BWA-MEM in $(pwd)"

    shopt -s nullglob
    local r1_files=( *_R1_other_cln.fastq )
    shopt -u nullglob

    if (( ${#r1_files[@]} == 0 )); then
        die "No *_R1_other_cln.fastq files found for mapping in $(pwd)"
    fi

    local file file2 outfile
    for file in "${r1_files[@]}"; do
        file2="${file/_R1_/_R2_}"
        outfile="${file%.fastq}.sam"
        require_file "$file2"
        bwa mem -t "$THREADS" -o "$outfile" "$REFERENCE" "$file" "$file2"
    done
}

process_bams() {
    require_cmd samtools
    require_cmd parallel

    enter_reads_dir
    echo "==> Converting, sorting, and summarizing BAM files in $(pwd)"
    shopt -s nullglob
    local sam_files=( *.sam )
    shopt -u nullglob

    if (( ${#sam_files[@]} == 0 )); then
        die "No SAM files found in $WORK_DIR"
    fi

    parallel -j "$THREADS" samtools view -Sb -o {.}.bam {} ::: "${sam_files[@]}"
    parallel -j "$THREADS" samtools sort -o {.}.sort.bam {} ::: *.bam
    parallel -j "$THREADS" 'samtools flagstat {} > {.}.flagstat' ::: *.sort.bam
}

run_snp_calling() {
    require_cmd java
    require_cmd samtools
    require_cmd parallel

    enter_reads_dir
    echo "==> SNP calling with Picard and GATK in $(pwd)"
    mkdir -p variants

    shopt -s nullglob
    local sort_bams=( *.sort.bam )
    shopt -u nullglob

    if (( ${#sort_bams[@]} == 0 )); then
        die "No *.sort.bam files found for SNP calling in $WORK_DIR"
    fi

    parallel -j "$THREADS" java "${java_tmp[@]}" -jar "$PICARD_JAR" MarkDuplicates \
        "INPUT={}" "OUTPUT={.}.md.bam" "METRICS_FILE={.}.metrics" \
        REMOVE_DUPLICATES=false ASSUME_SORTED=true VALIDATION_STRINGENCY=SILENT \
        ::: "${sort_bams[@]}"

    parallel -j "$THREADS" java "${java_tmp[@]}" -jar "$PICARD_JAR" AddOrReplaceReadGroups \
        "INPUT={}" "OUTPUT={}.rg.bam" SORT_ORDER=coordinate \
        "RGID={}" "RGLB=lib1" "RGPL=$RG_PLATFORM" "RGPU=$RG_PLATFORM_UNIT" \
        "RGSM={}" "RGCN=$RG_CENTER" "RGDS={}" \
        ::: *.md.bam

    parallel -j "$THREADS" samtools index {} ::: *.rg.bam

    parallel -j "$THREADS" java -jar "$GATK_JAR" HaplotypeCaller \
        -R "$REFERENCE" -I {} -O {.}.g.vcf -ERC GVCF \
        ::: *.rg.bam

    ls *.g.vcf > gvcf.list
    java "${java_tmp[@]}" -jar "$GATK_JAR" CombineGVCFs \
        -R "$REFERENCE" --variant gvcf.list -O variants/combined.g.vcf
}

if (( RUN_DEMUX )); then
    run_demux
    READS_DIR="$DEMUX_DIR"
elif [[ -n "$READS_DIR_ARG" ]]; then
    READS_DIR="$READS_DIR_ARG"
fi

if (( RUN_QC && RUN_DEMUX )); then
    run_qc "$WORK_DIR/$READS_DIR"
fi

if (( RUN_TRIM )); then
    run_trim
fi

if (( RUN_QC && (RUN_TRIM || !RUN_DEMUX) )); then
    if [[ "$READS_DIR" == "." ]]; then
        run_qc "$WORK_DIR"
    else
        run_qc "$WORK_DIR/$READS_DIR"
    fi
fi

if (( RUN_MAP )); then
    if [[ -n "$PICARD_JAR" ]]; then
        require_file "$PICARD_JAR"
    elif (( ! SKIP_INDEX )); then
        die "Picard JAR is required for reference indexing (-j/--picard-jar or PICARD_JAR)"
    fi
    run_mapping
    process_bams
fi

if (( RUN_SNP )); then
    run_snp_calling
fi

echo "==> Pipeline complete (work dir: $WORK_DIR)"
