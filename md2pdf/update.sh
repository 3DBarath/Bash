#!/bin/bash
# update.sh - Sync md2pdf & theme.css to ~/.local/bin/
# Run this after editing either file.

set -e

script_dir="$(dirname "$(realpath "$0")")"

echo "Syncing md2pdf.sh → ~/.local/bin/md2pdf"
cp "$script_dir/md2pdf.sh" ~/.local/bin/md2pdf
chmod +x ~/.local/bin/md2pdf

echo "Syncing theme.css → ~/.local/bin/theme.css"
cp "$script_dir/theme.css" ~/.local/bin/theme.css

echo "Syncing theme-dark.css → ~/.local/bin/theme-dark.css"
cp "$script_dir/theme-dark.css" ~/.local/bin/theme-dark.css

echo "Done! All files are up to date in ~/.local/bin/"
