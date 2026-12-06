
from pathlib import Path
from tkinter import Tk, filedialog

def remove_underscores():
    # Open file selection dialog
    root = Tk()
    root.withdraw()

    file_path = filedialog.askopenfilename(
        title="Select a file"
    )

    if not file_path:
        print("No file selected.")
        return

    file_path = Path(file_path)

    # Read file and remove underscores
    content = file_path.read_text(encoding="utf-8")
    modified_content = content.replace("_", "")

    # Save as a new file
    output_path = file_path.with_name(
        file_path.stem + "_cleaned" + file_path.suffix
    )

    output_path.write_text(modified_content, encoding="utf-8")

    print(f"Finished! Saved to: {output_path}")


if __name__ == "__main__":
    remove_underscores()
