# VLib++

Our version of the Vaehz UI Library, trimmed and modified for MAS Code Interpreter.

Original source: https://github.com/IcantAffordSynapse/vaehzlib (`src.lua`, fetched 2026-11-28).

## Changes in this version

- Trimmed to the controls MAS Code Interpreter uses: window/tabs, label, button, toggle, textbox and dropdown. No runtime `HttpGet` or `loadstring`.
- Added `Tab:CreateSlider` (bound drag, clamped value).
- Icon fonts are cached, drag connections are released.
- Button actions no longer wait for the press flash.
- Default toggles no longer run their callbacks while the window is built.
- Long textbox labels wrap instead of sliding under the input.
- `UpdateTheme` writes `TextColor3` only on text objects, and `PaintedIcon` reads the host colour only on text objects.

## Usage

```lua
local VLib = loadstring(readfile("VLib.lua"))()
local Window = VLib:CreateWindow({ Title = "My UI" })
```

Or copy `VLib.lua` to your executor's `workspace` folder and `require` it.
