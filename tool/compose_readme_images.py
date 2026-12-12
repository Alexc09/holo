#!/usr/bin/env python3
# Composes holo phone screenshots into README webp images.
# Usage: uv run --no-project --with pillow python tool/compose_readme_images.py <shots_dir>
# Render command: HOLO_SCREENS=1 HOLO_SHOTS_DIR=<shots_dir> ./test/screens/run_screens.sh test/store/store_shots_test.dart --plain-name '(tall)'

import sys
from pathlib import Path
from PIL import Image, ImageDraw

def round_corners(img, radius):
    """Apply rounded corners to an image."""
    mask = Image.new('L', img.size, 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle([(0, 0), img.size], radius=radius, fill=255)

    result = Image.new('RGBA', img.size, (255, 255, 255, 0))
    result.paste(img, (0, 0))
    result.putalpha(mask)
    return result

def add_outline(img, color=(220, 220, 220), width=2):
    """Add a thin outline around the image."""
    draw = ImageDraw.Draw(img)
    w, h = img.size
    radius = int(w * 0.06)
    draw.rounded_rectangle([(0, 0), (w-1, h-1)], radius=radius, outline=color, width=width)
    return img

def compose_phones(shots_dir, output_path, scenes, target_width):
    """Compose multiple phone screenshots into one image."""
    shots_dir = Path(shots_dir)

    # Load images
    images = []
    for scene in scenes:
        img_path = shots_dir / f"{scene}-tall.png"
        if not img_path.exists():
            print(f"Warning: {img_path} not found")
            return None
        images.append(Image.open(img_path))

    if not images:
        return None

    # Calculate dimensions
    num_phones = len(images)
    phone_height = 1080  # All phones same height

    # Scale phones to target height
    scaled_images = []
    for img in images:
        aspect = img.width / img.height
        new_width = int(phone_height * aspect)
        scaled = img.resize((new_width, phone_height), Image.Resampling.LANCZOS)
        scaled_images.append(scaled)

    # Calculate spacing
    total_phone_width = sum(img.width for img in scaled_images)
    margin = 40
    gap = (target_width - total_phone_width - 2 * margin) / (num_phones - 1) if num_phones > 1 else 0

    # Create canvas
    canvas_height = phone_height + 2 * margin
    canvas = Image.new('RGB', (target_width, canvas_height), (255, 255, 255))

    # Place phones
    x = margin
    for img in scaled_images:
        # Apply rounded corners
        radius = int(img.width * 0.06)
        rounded = round_corners(img.convert('RGBA'), radius)

        # Create a white background for this phone
        phone_bg = Image.new('RGB', img.size, (255, 255, 255))
        phone_bg.paste(rounded, (0, 0), rounded)

        # Add outline
        phone_bg = add_outline(phone_bg)

        # Paste onto canvas
        canvas.paste(phone_bg, (int(x), margin))
        x += img.width + gap

    # Save as webp
    output_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(output_path, 'WEBP', quality=82, method=6)

    # Check file size
    size_kb = output_path.stat().st_size / 1024
    if size_kb > 300:
        print(f"Warning: {output_path.name} is {size_kb:.1f} KB (over 300 KB)")

    return size_kb

def main():
    if len(sys.argv) < 2:
        print("Usage: python compose_readme_images.py <shots_dir>")
        sys.exit(1)

    shots_dir = sys.argv[1]
    output_dir = Path(__file__).parent.parent / 'docs' / 'images'

    compositions = [
        ('hero.webp', ['01-home', '03-transcript', '02-summary'], 1760),
        ('voices.webp', ['15-voices-unnamed', '16-voices-named', '32-voice-profiles'], 1760),
        ('transcript.webp', ['05-recorder', '03-transcript'], 1200),
        ('summary.webp', ['02-summary', '07-hold-menu'], 1200),
        ('find.webp', ['06-search', '43-find-jump'], 1200),
        ('ask.webp', ['09-ask-across', '04-chat', '10-citation-jump'], 1760),
        ('costs.webp', ['38-usage'], 640),
        ('providers.webp', ['11-ai-keys', '13-mode-cloud', '14-mode-phone'], 1760),
        ('phone-ai.webp', ['12-local-inference', '40-fan-local'], 1200),
        ('themes.webp', ['08-themes'], 640),
    ]

    results = []
    for filename, scenes, width in compositions:
        output_path = output_dir / filename
        size_kb = compose_phones(shots_dir, output_path, scenes, width)
        if size_kb:
            results.append(f"{filename}: {size_kb:.1f} KB ({', '.join(scenes)})")
        else:
            results.append(f"{filename}: FAILED")

    print("\nResults:")
    for r in results:
        print(f"  {r}")

if __name__ == '__main__':
    main()
