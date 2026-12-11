# MTC

Roblox Luau script for place `120925904082047`.

The repository contains the script only. Armor presets and UI settings are saved locally per Roblox account when the script runs.

## Run

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/micky2551/MTC/main/MTC.lua"))()
```

## Panda Auth key GUI

Upload `KeyLoader.lua` to Kryptic Vault with **V3-iVAL (Pelinda)** selected, then distribute the loader URL from the Vault. The key GUI copies the user's Get Key link and validates a pasted key before it loads `MTC.lua`.

`MTC.lua` remains public at the raw GitHub URL above, so this GUI is a convenience gate. For enforced key access, host the main payload inside Kryptic Vault and remove the public raw entry point.
