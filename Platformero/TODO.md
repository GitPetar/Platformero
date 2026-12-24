# TODO — Starstrider Roadmap

## Completed (v0.1.0)
- [x] LÖVE 2D project setup (`conf.lua`, `play.bat`) with zero external asset files
- [x] `32x32` procedural tile atlas + `SpriteBatch` renderer
- [x] `64x64` humanoid sprites (`player`, `raider`, `guardian`) + `128x128` Final Boss sprite
- [x] Superposition galaxy anchored at Central Hub `(0,0)` with on-demand cell collapse
- [x] 3 fuel versions with distinct Bulk space, jump power/Bulk, and Pixel cost
- [x] Integer Bulk capacity for Player Backpack & Ship Fuel Bay
- [x] Horizontally wrapping planet surface + cave shafts + caverns + deep dungeon vaults
- [x] Strategic Beam Portals (surface, mid-depth, deep vault)
- [x] Underground Suit Directional Flashlight Cone + crystal/portal lighting
- [x] Procedural weapons (`LMB` primary + `RMB` alt-ability), armor, and movement tech
- [x] 1 starting weapon slot, Hub QoL upgrades up to 3 slots, `1.5s` swap animation
- [x] Death -> nearest Hospital -> flat healing bill -> 50% + distance delivery Reclamation Impound
- [x] Loaner weapons + compound Debt interest ticking on in-game time
- [x] RPG XP leveling + allocatable stat points
- [x] Final Boss (`The Sovereign Architect`) + Victory state
- [x] Frequent pure-Lua auto-save + `--test` & `--smoke-render` checks
- [x] Living docs (`Alignment.md`, `AGENTS.md`, `Changelog.md`, `TODO.md`)

## Backlog (Post-v0.1.0)
- [x] Title Screen & Pause Menu options to **Load Saved Game** or **Start New Game**
- [x] **[Critical]** Fuel can't be sold or discarded (backpack + Ship Fuel Bay; sell at hubs for 25%, drop anywhere)
- [x] Render the actual Hub (walkable multi-room interior with stairs/elevators, doors, and `E` terminals for Hospital, Depot, QoL, Ship Dock)
- [x] Player no longer 'starts with debt': `--test`/`--smoke-render` were overwriting `savegame.lua`; test runs now never save
- [ ] Visual armor/rarity color tinting on the `64x64` player sprite when equipping suits
- [ ] Save/load exact planet chest/enemy cleared flags per visited star (compact bitmask)
- [ ] More enemy archetypes (shielded trooper, burrowing crawler, cave turret)
- [ ] Additional ranged/melee procedural alt-abilities (grapple hook, plasma turret, frost wall)
- [ ] Hub bounty contracts (bonus Pixels / Debt forgiveness for clearing Threat Vault Guardians)
- [ ] Biome weather effects (spores, ash embers, blizzard snow, acid rain)
- [ ] Mute / SFX volume toggle and Pause screen keybind legend
- [ ] Optional death-to-debt cap / debt collector event if debt climbs very high
- [ ] Re-verify `world.lua` `shortestDX` behavior across negative coordinates & deep wrapping combat
