# RAD-seq SNP Calling Pipeline

A bash pipeline for processing double-digest RAD-seq data from raw Illumina reads through demultiplexing, quality control, trimming, reference mapping, and GATK-based SNP calling. Originally developed for *Oenothera harringtonii*, but configurable for any reference genome via command-line options.

## Pipeline overview

```mermaid
flowchart TD
    subgraph inputs [Inputs]
        R1[Raw R1 FASTQ]
        R2[Raw R2 FASTQ]
        BC[Barcode file]
        REF[Reference FASTA]
    end

    subgraph stage1 [1. Demultiplex]
        RT[process_radtags<br/>ecoRI + MspI]
        DEMUX[demux1/<br/>*_R1_other.fastq<br/>*_R2_other.fastq]
    end

    subgraph stage2 [2. Quality control]
        FQ1[FastQC]
        MQ1[MultiQC report]
    end

    subgraph stage3 [3. Trim]
        TR[Trimmomatic PE]
        CLN[*_R1_other_cln.fastq<br/>*_R2_other_cln.fastq]
    end

    subgraph stage2b [2b. QC on cleaned reads]
        FQ2[FastQC]
        MQ2[MultiQC report]
    end

    subgraph stage4 [4. Map and process alignments]
        IDX[BWA index + samtools faidx<br/>+ Picard sequence dictionary]
        BWA[BWA-MEM]
        SAM[*.sam]
        BAM[*.bam → *.sort.bam]
        FS[flagstat summaries]
    end

    subgraph stage5 [5. SNP calling]
        MD[Picard MarkDuplicates]
        RG[Picard AddOrReplaceReadGroups]
        HC[GATK HaplotypeCaller<br/>per-sample gVCF]
        CG[GATK CombineGVCFs]
        OUT[variants/combined.g.vcf]
    end

    R1 --> RT
    R2 --> RT
    BC --> RT
    RT --> DEMUX
    DEMUX --> FQ1 --> MQ1
    DEMUX --> TR --> CLN
    CLN --> FQ2 --> MQ2
    REF --> IDX
    CLN --> BWA
    IDX --> BWA
    BWA --> SAM --> BAM --> FS
    BAM --> MD --> RG --> HC --> CG --> OUT
```

Each stage can be run independently with `--only-*` flags or skipped with `--skip-*` flags (see [Pipeline control](#pipeline-control)).

A standalone diagram is also available as [docs/pipeline.svg](docs/pipeline.svg) (for slides, wikis, etc.) and [docs/pipeline.mmd](docs/pipeline.mmd) (Mermaid source).

## Requirements

### Software

| Tool | Stage | Notes |
|------|-------|-------|
| [Stacks](https://catchenlab.life.illinois.edu/stacks/) (`process_radtags`) | Demultiplex | ecoRI/MspI double digest |
| [FastQC](https://www.bioinformatics.babraham.ac.uk/projects/fastqc/) | QC | |
| [MultiQC](https://multiqc.info/) | QC | |
| Java | Trim, SNP calling | |
| [Trimmomatic](http://www.usadellab.org/cms/?page=trimmomatic) | Trim | JAR + adapter FASTA |
| [BWA](http://bio-bwa.sourceforge.net/) | Mapping | |
| [samtools](http://www.htslib.org/) | BAM processing | |
| [GNU parallel](https://www.gnu.org/software/parallel/) | BAM + variant steps | |
| [Picard](https://broadinstitute.github.io/picard/) | SNP calling | JAR |
| [GATK](https://gatk.broadinstitute.org/) | SNP calling | JAR (tested with 4.x) |

### Reference and inputs

- Indexed reference FASTA (indexing is done automatically unless `--skip-index` is set)
- Barcode file compatible with `process_radtags`
- Paired-end raw FASTQ files for demultiplexing

## Quick start

```bash
git clone <repository-url>
cd RAD-seq
chmod +x run_OhSNPcalling.sh
```

### Full pipeline

```bash
./run_OhSNPcalling.sh \
  -d /path/to/workdir \
  -t 8 \
  -r /path/to/reference.fasta \
  --raw-r1 /path/to/B_1_R1.fastq \
  --raw-r2 /path/to/B_1_R2.fastq \
  --barcodes /path/to/barcodes/revbarcode_ver2.txt \
  --picard-jar /path/to/picard.jar \
  --gatk-jar /path/to/gatk-package-local.jar \
  --trimmomatic-jar /path/to/trimmomatic.jar \
  --trimmomatic-adapters /path/to/TruSeq3-PE.fa
```

### Mapping and SNP calling only

If reads are already demultiplexed and trimmed:

```bash
./run_OhSNPcalling.sh \
  -d /path/to/workdir \
  -t 8 \
  -r /path/to/reference.fasta \
  --reads-dir demux1 \
  --skip-demux --skip-qc --skip-trim \
  --picard-jar /path/to/picard.jar \
  --gatk-jar /path/to/gatk-package-local.jar
```

### Environment variables

Tool paths can be set once in your shell profile instead of passing flags each run:

```bash
export PICARD_JAR=/path/to/picard.jar
export GATK_JAR=/path/to/gatk-package-local.jar
export TRIMMOMATIC_JAR=/path/to/trimmomatic.jar
export TRIMMOMATIC_ADAPTERS=/path/to/TruSeq3-PE.fa
export ADAPTER_1=ACACTCTTTCCCTACACGACGCTCTTCCGATCT
export ADAPTER_2=GTGACTGGAGTTCAGACGTGTGCTCTTCCGATCT
```

## Command-line options

Run `./run_OhSNPcalling.sh --help` for the full list. Key options:

### General

| Option | Description | Default |
|--------|-------------|---------|
| `-d`, `--work-dir` | Working directory | current directory |
| `-t`, `--threads` | Thread count | `1` |
| `-r`, `--reference` | Reference genome FASTA | required for map/SNP |
| `--tmp-dir` | Java temporary directory | `WORK_DIR/tmp` |
| `-h`, `--help` | Show usage | |

### Tool paths

| Option | Env var |
|--------|---------|
| `-j`, `--picard-jar` | `PICARD_JAR` |
| `-g`, `--gatk-jar` | `GATK_JAR` |
| `--trimmomatic-jar` | `TRIMMOMATIC_JAR` |
| `--trimmomatic-adapters` | `TRIMMOMATIC_ADAPTERS` |

### Demultiplexing

| Option | Description | Default |
|--------|-------------|---------|
| `--raw-r1` | Raw read 1 FASTQ | |
| `--raw-r2` | Raw read 2 FASTQ | |
| `--barcodes` | Barcodes file | |
| `--demux-dir` | Demultiplex output directory | `demux1` |
| `--reads-dir` | Sample FASTQ/BAM directory | `.` or demux dir |
| `--adapter-1` | Read 1 adapter sequence | Illumina P5 (see below) |
| `--adapter-2` | Read 2 adapter sequence | Illumina P7 (see below) |

Default adapter sequences (Illumina TruSeq):

```
--adapter-1  ACACTCTTTCCCTACACGACGCTCTTCCGATCT
--adapter-2  GTGACTGGAGTTCAGACGTGTGCTCTTCCGATCT
```

### Read groups (Picard)

| Option | Default |
|--------|---------|
| `--rg-center` | `lab` |
| `--rg-platform` | `ILLUMINA` |
| `--rg-platform-unit` | `run` |

### Pipeline control

| Flag | Effect |
|------|--------|
| `--skip-demux` | Skip demultiplexing |
| `--skip-qc` | Skip FastQC and MultiQC |
| `--skip-trim` | Skip Trimmomatic |
| `--skip-index` | Skip reference indexing |
| `--only-demux` | Run demultiplexing only |
| `--only-qc` | Run QC only |
| `--only-trim` | Run trimming only |
| `--only-map` | Run mapping and BAM processing only |
| `--only-snp` | Run SNP calling only |

Only one `--only-*` flag may be used at a time.

## Outputs

After a full run, expect files roughly along these lines (inside `--work-dir`, typically under `demux1/`):

| Stage | Output |
|-------|--------|
| Demultiplex | `demux1/*_R1_other.fastq`, `*_R2_other.fastq` |
| Trim | `*_R1_other_cln.fastq`, `*_R2_other_cln.fastq` |
| Map | `*.sam`, `*.bam`, `*.sort.bam`, `*.flagstat` |
| SNP calling | `*.md.bam`, `*.rg.bam`, `*.g.vcf`, `variants/combined.g.vcf` |

QC reports are written under `multiqc_report/` in the directory being assessed.

## File naming conventions

The pipeline expects `process_radtags` output naming:

- Paired demuxed reads: `sample_R1_other.fastq` / `sample_R2_other.fastq`
- After Trimmomatic: `sample_R1_other_cln.fastq` / `sample_R2_other_cln.fastq`

Mapping loops over `*_R1_other_cln.fastq` and automatically pairs the corresponding `_R2_` mate.

## Restriction enzymes

Demultiplexing is configured for a double digest with:

- **ecoRI** (`--renz_1`)
- **MspI** (`--renz_2`)

These are fixed in the current script. Open an issue or edit `run_demux()` if your library prep used different enzymes.

## Troubleshooting

| Problem | Likely cause |
|---------|----------------|
| `No *_R1_other.fastq files found` | Demux did not run, or `--reads-dir` points to the wrong folder |
| `No *_R1_other_cln.fastq files found` | Trimming was skipped or failed |
| `Picard JAR is required` | Set `-j` / `PICARD_JAR` before mapping or SNP calling |
| `Reference FASTA is required` | Pass `-r /path/to/reference.fasta` |
| Parallel errors | Ensure GNU `parallel` is installed and on `PATH` |

## Citation

If you use this pipeline, please cite the underlying tools (Stacks, BWA, GATK, Picard, Trimmomatic, FastQC, MultiQC) appropriate to your analysis.

## License

Add your license here (e.g. MIT, GPL-3.0).
