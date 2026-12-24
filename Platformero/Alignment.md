# Alignment — User Directives, Design & Preferences

Living source of truth for what the user asked for, decided, and prefers. Update this file whenever the user gives new instructions or changes direction.

## Priorities (Strict Order)
1. **Lowest token cost** — terse, idiomatic LuaJIT code, minimal boilerplate, batched edits, few turns.
2. **Runtime efficiency** — LuaJIT + FFI flat buffers, batched OpenGL (`SpriteBatch`), distance-culled AI updates.
3. **Minimal memory footprint** — superposition galaxy (no pre-generated star array), single active planet buffer in RAM, procedural in-memory sprites/audio.

## Confirmed Design Decisions
- **Genre & Core Fantasy**: Standalone 2D Starbound-style sci-fi action RPG/platformer **without mining or base building**.
- **Runtime**: LÖVE 2D 11.5 (LuaJIT), already installed at `C:\Program Files\LOVE\love.exe`.
- **Visual Scale & Lighting**:
  - `64x64` px humanoid character scale with curated external pixel-art packs staged in `starstrider/assets/` (bright, lush, sunny *Terraria / Starbound / Stardew Valley / Eternal Daughter* aesthetic: `High Forest 2.3`, `SunnyLand`, `Magic-Cliffs-Gamekit`, `CraftPix Industrial Zone`), neighbor autotiling, multi-frame animations, and looping ambient music (`[M]` toggle).
  - `32x32` px world tiles.
  - Underground visibility via **Suit Directional Flashlight Cone** tracking mouse aim + ambient player/crystal/portal glow.
- **Galaxy & Travel**:
  - Start inside the walkable **Central Hub** `(0, 0)` (3-deck multi-room station interior with bulkhead doors, diagonal stairs, Turbolift elevator, docked Starship, NPCs, and `[E]` consoles for Nav/Star Map, Hospital & Reclamation, Fuel & Armory Depot, QoL Engineering, and Personal Cargo Locker).
  - Galaxy exists in **superposition**, collapsed deterministically on demand per coordinate cell.
  - Ship consumes **fuel per unit of distance traveled** (LY).
  - Fuel can be bought, scavenged, or looted.
  - **3 distinct fuel versions**, each taking a different integer **Bulk** space, giving different jump power per Bulk, and costing different Pixel amounts.
  - Both Player Backpack and Ship Fuel Bay use **integer Bulk space units**.
- **World & Portals**:
  - **Full horizontally wrapping planet surface** + continuous **underground caves & ruin dungeons**.
  - Beam to and from the Ship strictly via **strategically generated Beam Portals** (surface, mid-depth caverns, deep vaults).
- **Combat & Weapon Loadout**:
  - Randomized procedural ranged guns and melee weapons (rarities, elements, stats).
  - `LMB` = Primary Attack; `RMB` = Procedural Alt-Ability (grenade, burst, EMP, recoil, parry, blink strike, slam, whirlwind).
  - Start with **1 weapon slot**. Buy QoL upgrades to unlock up to **3 weapon slots**.
  - Swapping weapons triggers a **1.5-second swap animation** (blocks attacks during draw).
- **Death, Hospital, Reclamation & Debt**:
  - Dying warps player & ship to the **nearest Hospital / Reclamation Hub**.
  - **Flat Pixel healing bill** charged immediately (shortfall adds to **Debt**).
  - Lost gear moves to **Reclamation Impound**, reclaimable at **50% item value discount + delivery fee scaling with distance to nearest reclamation service**.
  - Unclaimed gear waits indefinitely in Impound.
  - Player can rent **Loaner weapons** (charged to Pixels or Debt) to avoid unarmed soft-locks.
  - **Debt accumulates compound interest over in-game time** (5% every 60s of `gameTime`; travel advances `gameTime`).
- **Progression & Endgame**:
  - **RPG XP leveling** (allocatable stat points on level-up) + procedural gear + Hub QoL upgrades.
  - **Auto-save frequently** (timer + key events + quit) with explicit **Title Screen / Pause Menu** choice to **Load Saved Game** or **Start New Game**.
  - **End-game goal**: defeat the Final Boss (`The Sovereign Architect` at `Singularity Citadel`, coords `(68, 51)`).
- **Economy & Code Standards**:
  - Fuel pricing computed via `power * BASE_FUEL_COST * GLOBAL_CASH_MULTIPLIER / sqrt(bulk)` (`BASE_FUEL_COST = 2`, `GLOBAL_CASH_MULTIPLIER = 1`), with `FUEL_SELL_RATIO = 0.25` (sell at Hubs only; drop anywhere).
  - Avoid magic numbers; prefer named constants.
- **Documentation Preference**:
  - Maintain `Alignment.md`, `AGENTS.md`, `Changelog.md`, and `TODO.md`.
