Here is the `README.md` file, ready to go:

```markdown
# Music.App Stealth Launcher

A self-contained, compiled AppleScript execution engine disguised as a shell script. It natively launches Apple Music in MiniPlayer mode, queues an entire album or playlist, and hides all UI chrome—operating entirely out of a persistent RAM disk to avoid SSD writes and maintain stealth.

## Architecture

The system consists of four primary components:

1. **`generate_music_launcher.applescript`**: The core AppleScript logic. It is parameterized via `on run argv` to accept dynamic arguments at runtime.
2. **`build.sh`**: The build pipeline. It compiles the AppleScript to a binary `.scpt`, base64 encodes it, and injects it into a generated Bash template. It also handles dynamic injection of user configurations (URL, Timestamp).
3. **`music_launcher.sh`** (Generated Output): The distributable runtime script. It parses web DOM via `curl` + `ripgrep`, manages a RAM disk, decodes the embedded compiled AppleScript, and executes it.
4. **`ramdisk.sh`**: A standalone utility to manually manage the persistent RAM disk used by the execution engine.

---

## Critical Implementation Details (For LLMs / Developers)

This project relies on several unconventional hacks to bypass strict limitations in macOS, AppleScript, and Music.app. **Do not modify these behaviors without understanding the underlying OS constraints.**

### 1. The `osascript` Memory-Mapping Constraint
* **Limitation:** `osascript` uses the `mmap()` system call to load compiled `.scpt` binary files. It physically cannot read compiled binary data from a standard input pipe or Bash Process Substitution (`<(...)`). Attempting to pipe a binary `.scpt` results in `I/O error (bummers)`.
* **Workaround:** The compiled script *must* be written to a physical file path. To avoid writing to the SSD, the runtime script decodes the base64 string directly into a ghost file (`music_XXXXXX.scpt`) on a persistent RAM disk, executes it, and deletes it instantly via a `trap`.

### 2. The AppleScript `-10001` Descriptor Type Mismatch
* **Limitation:** Music.app's AppleScript dictionary is notoriously broken on older macOS versions. Passing a list of tracks to the `play` command (e.g., `play (every track whose album contains X)`) or attempting to `duplicate` a list of tracks to a playlist will crash with `-10001`. Furthermore, iterating over `every window` and reading the `name` property of hidden/phantom UI elements throws the exact same `-10001` error.
* **Workaround:** 
  1. **Playback:** The script completely bypasses AppleScript's `play` commands. Instead, it passes the native `musics://` URL to macOS's Bash `open` command. This tells the OS to natively handle the URL, forcing Music.app to queue the entire album sequentially without AppleScript crashing.
  2. **Window Management:** The script never iterates over `every window whose name is not...`. It explicitly targets `close window "Music"`, wrapped in a `try` block to ignore failures.

### 3. The AppleScript `-2741` Expected Class Name Error
* **Limitation:** On macOS Catalina and Big Sur, `album` is only recognized by the AppleScript compiler as a *property* of a track, not a *class*. Attempting to compile `play (first album whose name contains X)` fails at compile time with `-2741`.
* **Workaround:** Because the script is pre-compiled on the build machine, we bypassed this by using the Bash `open` command for playback. The AppleScript no longer needs to reference the `album` class at all.

### 4. The MiniPlayer Toggle State Bug
* **Limitation:** The menu item "Switch to MiniPlayer" is a toggle. If MiniPlayer is already the active window and the script clicks this menu item, it *toggles it off*, closing the MiniPlayer and reverting to the main window.
* **Workaround:** Before clicking the menu item, the script explicitly checks if `window "MiniPlayer"` exists. If it does, the menu click is skipped.

### 5. macOS RAM Disk Resizing
* **Limitation:** A raw RAM disk created via `hdiutil attach -nomount ram://` allocates a fixed block of memory. It cannot be resized in place.
* **Workaround:** To "resize" the persistent RAM disk, the scripts perform a **Live Transplant**: they copy the existing files to a temporary backup in `/tmp/`, eject the old RAM disk, allocate a new larger RAM disk, format it, and copy the files back. The `.ramdisk_size` marker file is used to track the requested size and prevent `diskutil` filesystem overhead from triggering false size mismatches.

### 6. DOM Parsing via `curl` + `ripgrep`
* **Limitation:** Spinning up a Python interpreter on every launch added ~300ms of latency.
* **Workaround:** Title extraction is done natively in Bash. `curl` fetches the HTML. `rg` (ripgrep) extracts the inner HTML of the `<h1 data-testid="non-editable-product-title">` using a regex capture group (`-o -r '$1'`). `sed` strips any residual nested HTML tags (like `<span>`) and trims whitespace.

---

## Build & Runtime Pipeline

### Build Time (`./build.sh`)
1. Reads `MUSIC_URL` and `START_TIMESTAMP` from its header.
2. Strips `http://` or `https://` from the URL and dynamically injects `musics://` into the output script.
3. Compiles `generate_music_launcher.applescript` directly to the RAM disk.
4. Base64 encodes the compiled binary and injects it into `EMBEDDED_APPLESCRIPT_B64` inside `music_launcher.sh`.
5. Uses unquoted heredocs (`HEADER_EOF`) for variable evaluation, and single-quoted heredocs (`'RUNTIME_EOF'`) to preserve Bash/Python variables verbatim for runtime.

### Run Time (`./music_launcher.sh`)
1. **Dependency Check:** Ensures `curl` and `rg` are installed.
2. **DOM Parse:** Fetches the Apple Music URL, extracts the album/playlist title.
3. **Native Queue:** Executes `open "$MUSIC_URL"` to natively queue the album in Music.app.
4. **RAM Disk Ensure:** Checks if `/Volumes/RAMDisk` exists and has enough space. If not, it creates it or performs a Live Transplant resize.
5. **Execute Stealth:** Decodes `EMBEDDED_APPLESCRIPT_B64` to a ghost `.scpt` file on the RAM disk.
6. **AppleScript Takes Over:** 
   * Sets `song repeat to 2` (Repeat All).
   * Checks if MiniPlayer is open; opens it if not via UI scripting.
   * Closes the main "Music" window.
   * Seeks to `START_TIMESTAMP` if provided.
   * Verifies playback started; throws a native macOS alert if it failed.

---

## RAM Disk Utility (`ramdisk.sh`)

Standalone manager for the persistent RAM disk used by the launcher.

**Size Format:** Accepts human-readable sizes (e.g., `5G`, `512M`, `10K`).

**Commands:**
* `./ramdisk.sh create [size]`: Mounts and formats the RAM disk. If it already exists with the correct size, it does nothing. If the size differs, it falls back to the Resize logic.
* `./ramdisk.sh resize [size]`: Performs the Live Transplant (backups to `/tmp/`, destroys old disk, creates new disk, restores files). Refuses to resize if existing data exceeds the new target size.
* `./ramdisk.sh destroy`: Ejects the RAM disk, freeing the allocated memory back to the system.
* `./ramdisk.sh status`: Displays mount status and disk usage.
```
