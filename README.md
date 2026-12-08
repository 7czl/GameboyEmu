# gbemu

A Game Boy (DMG) and Game Boy Color (CGB) emulator written in Zig.

![gbemu](https://img.shields.io/badge/zig-0.17.1+-orange) ![platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Windows-blue)

## Features

- Full DMG and CGB support
- Cycle-accurate CPU (Sharp LR35902)
- Pixel FIFO PPU rendering
- 4-channel APU with audio output
- MBC1, MBC2, MBC3 (with RTC), MBC5 support
- Battery-backed save files (.sav)
- Save states with multiple slots
- Game controller support with hot-plug
- Drag-and-drop ROM loading
- Fast-forward mode
- DMG palette customization

## Building

Requires Zig 0.17.1+ and SDL2.

```bash
# Install SDL2 (macOS)
brew install sdl2

# Install SDL2 (Ubuntu/Debian)
sudo apt install libsdl2-dev

# Build
zig build

# Run
zig build run -- path/to/rom.gb
```

## Controls

### Keyboard

| Key | Action |
|-----|--------|
| W/A/S/D | D-Pad |
| J | A Button |
| K | B Button |
| Enter | Start |
| Backspace | Select |
| Space | Fast Forward (hold) |
| P | Pause |
| R | Reset |
| C | Cycle DMG Palette |
| 1-5 | Window Scale |
| F11 | Toggle Fullscreen |
| Esc | Quit |

### Save States

| Key | Action |
|-----|--------|
| F1-F4 | Select Slot 1-4 |
| F5 | Save State |
| F8 | Load State |

### Audio

| Key | Action |
|-----|--------|
| + | Volume Up |
| - | Volume Down |

### Game Controller

- D-Pad / Left Stick: Movement
- A/X: A Button
- B/Y: B Button
- Start: Start
- Back/Select: Select
- Right Shoulder: Fast Forward

## Headless Mode

For automated testing (e.g., Blargg test ROMs):

```bash
zig build run -- --headless --max-cycles 500000000 rom.gb
```

## Command Line Options

| Option | Description |
|--------|-------------|
| `--headless` | Run without display |
| `--max-cycles N` | Exit after N CPU cycles |
| `--boot-rom FILE` | Use custom boot ROM |
| `--dmg` | Force DMG mode for CGB games |

## Project Structure

```
src/
├── main.zig      # Entry point, SDL, ROM loading
├── cpu.zig       # LR35902 CPU emulation
├── bus.zig       # Memory bus, I/O registers
├── ppu.zig       # Pixel Processing Unit
├── apu.zig       # Audio Processing Unit
├── timer.zig     # System timer
├── display.zig   # Framebuffer, OSD
├── joypad.zig    # Input handling
├── mbc.zig       # Memory Bank Controllers
├── savestate.zig # Save state serialization
└── header.zig    # ROM header parsing
```

## Test ROMs

Passes Blargg's CPU, timing, sound, and OAM bug test suites.

The test runner builds with `ReleaseFast` and runs the full Blargg suite in
headless mode:

```bash
git submodule update --init --recursive
./tools/run-test-roms.sh
```

Useful options:

```bash
./tools/run-test-roms.sh --all          # also run individual cpu_instrs ROMs
./tools/run-test-roms.sh --no-build     # reuse zig-out/bin/gbemu
./tools/run-test-roms.sh --optimize Debug
```

The Mooneye acceptance and emulator-only suites are also wired up:

```bash
./tools/run-mooneye-tests.sh
```

The prebuilt ROM archive is downloaded once into `mooneye-tests/` (ignored by
git). Known failures are tracked in `tools/mooneye-known-failures.txt`; CI
fails only when a test outside that list regresses.

Logs are written to `zig-out/test-logs/` and `zig-out/mooneye-logs/`. CI runs
the same scripts on every push and pull request.

## License

MIT
