#!/bin/bash

# md2pdf - Create markdown file and convert to PDF with pandoc
# Usage: md2pdf [filename.md]
#        md2pdf --dark [filename.md]
#        md2pdf -d [filename.md]
#        md2pdf --both [filename.md]
#        md2pdf -b [filename.md]

set -e

# Default: light theme
dark_mode=false
both_mode=false

# Parse flags
while [[ "$1" =~ ^- ]]; do
    case "$1" in
        --dark|-d)
            dark_mode=true
            shift
            ;;
        --both|-b)
            both_mode=true
            dark_mode=true
            shift
            ;;
        --help|-h)
            echo "Usage: md2pdf [options] [filename.md]"
            echo ""
            echo "Options:"
            echo "  -d, --dark    Generate PDF with dark theme"
            echo "  -b, --both    Generate both light and dark PDFs"
            echo "  -h, --help    Show this help"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: md2pdf [--dark|-d] [filename.md]"
            exit 1
            ;;
    esac
done

# Fail fast if conversion tools are missing, before opening the editor
for tool in pandoc weasyprint; do
    if ! command -v "$tool" &> /dev/null; then
        echo "Error: '$tool' not found. Install it first, e.g. on Arch/CachyOS: sudo pacman -S pandoc weasyprint"
        exit 1
    fi
done

# Determine filename
if [[ -n "$1" ]]; then
    filename="$1"
else
    read -p "Enter filename (with .md extension): " filename
fi

# Add .md extension if missing
if [[ ! "$filename" =~ \.md$ ]]; then
    filename="${filename}.md"
fi

# Pick editor: micro > nano
editor=""
if command -v micro &> /dev/null; then
    editor="micro"
elif command -v nano &> /dev/null; then
    editor="nano"
else
    echo "Error: Neither 'micro' nor 'nano' found. Please install one first."
    exit 1
fi

# Open editor — user pastes content and saves+closes
$editor "$filename"

# Abort if file is empty or wasn't created
if [[ ! -f "$filename" ]]; then
    echo "File '$filename' was not created. Aborting."
    exit 1
fi

if [[ ! -s "$filename" ]]; then
    echo "File '$filename' is empty. Aborting."
    exit 1
fi

script_dir="$(dirname "$(realpath "$0")")"

# Helper: generate a PDF given a theme CSS and output name
generate_pdf() {
    local css="$1"
    local highlight="$2"
    local output="$3"
    local label="$4"

    if [[ ! -f "$css" ]]; then
        echo "Warning: $css not found. Skipping $label."
        return
    fi

    echo "Converting '$filename' → '$output' ($label) ..."
    pandoc "$filename" \
        -t html5 \
        --mathjax \
        -c "$css" \
        --pdf-engine=weasyprint \
        --highlight-style="$highlight" \
        --metadata title="$(basename "$filename" .md)" \
        -o "$output"
    echo "Created: $output"
}

if [[ "$both_mode" == true ]]; then
    # Light PDF
    light_pdf="${filename%.md}.pdf"
    generate_pdf "$script_dir/theme.css" "tango" "$light_pdf" "light"
    # Dark PDF
    dark_pdf="${filename%.md}-dark.pdf"
    generate_pdf "$script_dir/theme-dark.css" "pygments" "$dark_pdf" "dark"
elif [[ "$dark_mode" == true ]]; then
    dark_pdf="${filename%.md}.pdf"
    generate_pdf "$script_dir/theme-dark.css" "pygments" "$dark_pdf" "dark"
else
    light_pdf="${filename%.md}.pdf"
    generate_pdf "$script_dir/theme.css" "tango" "$light_pdf" "light"
fi

echo "Done!"
