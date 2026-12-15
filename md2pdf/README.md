# MD2PDF

Convert Markdown files to beautifully styled PDFs with one command.

## 📋 Prerequisites

- [pandoc](https://pandoc.org/)
- [weasyprint](https://doc.courtbouillon.org/weasyprint/)
  - Arch/CachyOS: `sudo pacman -S pandoc weasyprint`
- A terminal-based editor like `micro` or `nano`

## 🚀 Usage

```bash
md2pdf                    # prompts for filename
md2pdf myfile.md          # or pass directly
md2pdf --dark myfile.md   # generate with dark theme
md2pdf -d                 # dark mode, prompts for filename
md2pdf -b myfile.md       # both light and dark PDFs
```

1. Enter a filename (`.md` added automatically if missing)
2. Paste your markdown content into the editor that opens
3. Save and close the editor
4. A PDF is generated alongside the `.md` file

### Dark Mode

Use the `--dark` (or `-d`) flag to generate a PDF with a dark theme — perfect for
reading in low-light environments or if you just prefer dark backgrounds.

### Both Modes

Use `--both` (or `-b`) to generate both light and dark PDFs in one go. The dark
copy gets a `-dark` suffix (e.g. `myfile-dark.pdf`) so they don't overwrite each other.

## 🎨 Styling

The generated PDF uses `theme.css` for professional formatting with:
- Syntax-highlighted code blocks (Tango theme)
- Styled tables, blockquotes, lists, and images
- Page numbers in the footer
- Print-friendly page breaks

## 📁 Project Structure

```
MD2PDF/
├── md2pdf.sh         # Main script
├── theme.css         # Light PDF stylesheet
├── theme-dark.css    # Dark PDF stylesheet
├── update.sh         # Sync to ~/.local/bin/
└── README.md         # This file
```

## 🔄 Updating

After editing files, sync to `~/.local/bin/`:

```bash
bash ~/Documents/Bash/md2pdf/update.sh
```
