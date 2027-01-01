# WorldGen.md — Expandable Procedural Generation & Living Economy Blueprint

> [!NOTE]
> **Status:** Locked Design Specification (zero runtime `.lua` code changes yet).
> Grounded in Starbound's proven layered generator (`terrestrial_worlds.config`, `distributions.config`, `.dungeon` part stitching) evolved with **causal macro-to-micro economy, Pareto planet sizes, 2–5 allyable Voronoi factions, and active-bubble real-time simulation**.

---

## 1. Core Expandability Principles (5 Non-Negotiable Rules)

1. **Semantic Indirection Everywhere**:
   - Biomes, settlements, microdungeons, and dungeon instances **never hardcode raw tile IDs or species** inside structural layouts.
   - Layouts reference **semantic tile roles** (`WALL_PRIMARY`, `WALL_TRIM`, `FLOOR`, `PLATFORM`, `PILLAR`, `HAZARD`, `ORE_COMMON`, `AIR`, `IGNORE`) and **semantic slot roles** (`vendor`, `guard_post`, `smelter`, `hydroponics`, `cargo_pad`, `dungeon_portal`, `villager`, `chest`, `boss_altar`).
   - Concrete tiles resolve at stamp-time through a **`FactionPalette` + `BiomeWeathering`** lookup. Adding 100 new tiles later never breaks old blueprints.
2. **Pure Registry Auto-Discovery**:
   - Adding a new tile, biome, faction, grammar part, facility, microdungeon, or creature means adding **one pure-Lua data entry** — zero edits to `planet_generator.lua`.
3. **Isolated Layered Seed Sub-Streams**:
   - Derive independent deterministic RNG streams from `planetSeed` via `Random.makeHash(planetSeed, STREAM_ID, ...)`:
     - `STREAM_PROFILE` (Layer 0 physics, resources, faction, `civTier`)
     - `STREAM_REGIONS` (horizontal biome regions & vertical strata bounds)
     - `STREAM_TERRAIN` (surface height profile & strata composition)
     - `STREAM_CAVES` (winding tunnels, caverns, vaults, shafts)
     - `STREAM_SETTLEMENTS` (connector grammar stitching & `SettlementSpec`)
     - `STREAM_MICRODUNGEONS` (terrain-conforming story beats)
     - `STREAM_LOOT` (chests, deposits, caches)
     - `STREAM_ECOLOGY` (future wildlife/evolution seeding)
   - Adding a new microdungeon, creature, or prop later **never shifts terrain heights or settlement coordinates** on existing seeds.
4. **Strict Separation of Immutable World Gen vs. Mutable Runtime State**:
   - The generator emits deterministic baseline tiles + metadata (`WorldMeta`).
   - `WorldManager` persists **only sparse runtime deltas** (tile edits, opened chests, settlement economic state), keeping save files tiny even on rare giant Pareto planets.
5. **Unified World & Instance Contract**:
   - **Handcrafted Main Planets** (e.g., *Verdant Prime*, *Singularity Citadel*, story worlds), **Generated Pareto Planets**, and **Handcrafted or Grammar-Stitched Dungeon Instances** (`noWrap = true`) all emit the exact same `world` struct + metadata contract and register uniformly with `WorldManager`.

---

## 2. Four-Layer Causal Pipeline

```mermaid
flowchart TD
    G["Layer 0: Superposition Galaxy & Voronoi Factions (2-5 Major Factions, O(1) lookup)"] --> P["PlanetProfile (Pareto size, gravity, temp, moisture, resourceWealth, civTier)"]
    P --> R["Layer 1: Stratified Regions & Gravity-Aware Terrain (Auto-matched Biomes + vertical strata)"]
    R --> S["Layer 2: Connector Grammar Solver & Microdungeons (ASCII Parts + Semantic Palettes + Foundations)"]
    S --> I["Unified World / Instance Contract + SettlementSpec (facilities, tradeLinks, safeZones, portals)"]
    I --> E["Layer 3: Active-Bubble 1 Hz Real-Time Economy + Lazy Catch-Up (Supply/Demand, Crafting, Trade)"]
    I --> C["Future Milestone 4: Living Ecosystems & Evolution (world.regions, strata, dens, safeZones)"]
```

### Layer 0 — Galaxy & Causal `PlanetProfile`
- **Pareto Planet Sizes**: Continuous heavy-tail distribution matching Platformero's loot philosophy (`W = clamp_soft(baseW * paretoRoll)`):
  - Tiny moons / asteroids: `~160–240` tiles wide
  - Common worlds: `~320–560` tiles wide
  - Rare giant frontier worlds: `~800–1400+` tiles wide
  - Height scales gently with width so deep strata and caverns breathe. Even `2048×384` in our `ffi` `uint8_t` grid is `< 1 MB` in RAM; **chunked `SpriteBatch` rendering** keeps giant worlds at 60 FPS.
- **Handcrafted Overrides**: Main story planets and handcrafted dungeons declare explicit dimensions, **hand-picked gravity**, and custom generators/blueprints.
- **Causal Attributes**: `radius` (Pareto), `density → gravity`, `temperature`, `moisture`, `resourceWealth = { ore, fuel, bio, tech }`, and `civTier` (`wild | outpost | colony | core_hub`).
- **2–5 Major Factions via Coarse Voronoi Territories**: Deterministically resolves faction sovereignty, border warzones, and uncharted frontier space in `O(1)` across the infinite Superposition Star Map.

### Layer 1 — Stratified Biomes & Gravity-Aware Terrain
- **Vertical Strata**: `Sky` → `Surface` → `Subsurface` → `Deep Caverns` → `Core`.
- **Horizontal Regions**: `1..N` biome regions scaled by Pareto width, smoothly blended via cosine interpolation (`StarterPlanetGenerator.composeHeightProfile`).
- **Auto-Matching Biomes**: Each biome declares `tempRange`, `moistureRange`, `gravRange`, `strataAllowed`, semantic `tilePalette`, `hazards`, `microdungeonTags`, and `floraRules`.
- **Gravity-Aware Spacing**: On generated worlds, shaft platform intervals, jumpable ledge heights, and clearance checks scale from `world.gravity` whenever possible (`jumpHeight ≈ jumpVel² / (2 * g)`), paired with lightweight doorway/portal sanity checks (no boxy forced terraces).

### Layer 2 — Starbound-Style Connector Grammar, Palettes & Instances
- **Why Starbound Feels Infinite**: Towns are stitched from small handcrafted **parts** (`10–35` tiles) tagged with typed **edge connectors** (`street_L`, `street_R`, `stairs_up`, `stairs_down`, `roof_port`, `door_instance`) and **rules** (`minCount`, `maxCount`, `noAdjacentRepeat`, `surfaceOnly`, `undergroundOnly`, `economyRoles`, `factionTags`).
- **Anchor-Growth + Backtracking Solver**:
  1. Picks a seed anchor driven by `civTier` & `economyRole` (e.g., *Mining Colony* → Cargo Pad + Drill Tower; *Agri-Settlement* → Plaza + Hydroponics; *Frontier Outpost* → Watchtower + Guard Post; *Dungeon Instance* → Entrance Hall).
  2. Iteratively attaches weighted legal parts onto open connectors until part budget is met.
  3. Caps remaining open connectors with end-cap parts.
  4. Extends foundation pillars cleanly down to solid ground and carves unobstructed headroom above doors.
  5. Resolves semantic tile roles via **`FactionPalette` + `BiomeWeathering`** (`15` parts × `4` factions × `5+` biomes → thousands of distinct settlements).
- **First-Class `SettlementSpec` Output**: Every stitched town emits its real gameplay footprint (`facilities`, `guardPosts`, `dungeonPortals`, `localDeposits`, `tradeLinks`, `safeZones`), linking architecture directly to live economy.

### Layer 3 — Real-Time Economy, Factions & Future Ecosystem Hooks
- **Active-Bubble Real-Time Economy + Lazy Catch-Up**:
  - Active/visited settlements (both **intra-planet** between towns on large Pareto planets and **inter-planet** between nearby star systems) run as lightweight `EconomicNode`s inside `ServerCore`, ticking at `~1 Hz`.
  - Economy tracks live **supply/demand prices**, **crafting throughput** (directly enabled by stitched `SettlementSpec.facilities` such as `smelter`, `hydroponics`, `market`, `cargo_pad`), **trade caravans**, and **cultural demand**.
  - Unvisited stars remain in superposition; hibernated settlements **fast-forward lazily** by `now - lastSimTime` when revisited.
- **2–5 Allyable Major Factions**: Player standing/reputation unlocks trade discounts, faction crafting recipes, safe guard zones, and faction-specific dungeon instances.
- **Deferred Ecosystem & Evolution Hooks**: World generation leaves clean spatial metadata (`world.planetProfile`, `world.regions`, `world.strata`, `world.settlementSafeZones`, `world.dens`) so future creature evolution, trophic food chains, and breeding plug straight in with zero generator rewrites.

---

## 3. Reference Pure-Lua Schemas

### `PlanetProfile`
```lua
local PlanetProfile = {
    isHandcrafted = false,
    seed = 10001,
    widthTiles = 480,           -- Pareto-distributed for generated worlds
    heightTiles = 192,          -- Scaled gently with widthTiles
    gravityMult = 0.92,         -- Hand-picked on handcrafted planets/dungeons
    temperature = 0.58,         -- [0 = frozen .. 1 = volcanic]
    moisture = 0.64,            -- [0 = arid .. 1 = oceanic/lush]
    resourceWealth = {
        ore = 0.75,
        fuel = 0.30,
        bio = 0.80,
        tech = 0.20,
    },
    civTier = "colony",         -- "wild" | "outpost" | "colony" | "core_hub"
    factionId = "corporate",    -- From O(1) Voronoi territory lookup
    borderTension = 0.15,       -- [0..1] higher near rival Voronoi borders
}
```

### `BiomeDef`
```lua
local BiomeDef = {
    id = "verdant_meadow",
    name = "Emerald Meadow",
    tempRange = { 0.35, 0.75 },
    moistureRange = { 0.45, 0.90 },
    gravRange = { 0.40, 1.80 },
    strataAllowed = { "surface", "subsurface" },
    terrainStyle = "rolling_hills",
    tilePalette = {
        SURFACE_TOP = "TURF",
        SOIL = "DIRT",
        BASE_ROCK = "ROCK",
        HAZARD = "HAZARD",
        ORE_COMMON = "BRITTLE_ROCK",
    },
    microdungeonTags = { "ruin", "crashed_pod", "shrine" },
    floraRules = { treeSet = "oak_pine", clumpChance = 0.45 },
}
```

### `FactionDef`
```lua
local FactionDef = {
    id = "corporate",
    displayName = "Aegis Directorate",
    cultureTags = { "industrial", "order", "high_tech" },
    economySpecialties = { "weapons", "ship_fuel", "refined_ore" },
    palette = {
        WALL_PRIMARY = "METAL",
        WALL_TRIM = "RUIN",
        FLOOR = "METAL",
        PLATFORM = "CATWALK",
        PILLAR = "PILLAR",
    },
    guardDefId = "guard",
}
```

### `GrammarPart`
```lua
local GrammarPart = {
    id = "market_booth_01",
    economyRoles = { "trade", "colony", "core_hub" },
    factionTags = { "any" },
    rules = { minCount = 0, maxCount = 2, noAdjacentRepeat = true, surfaceOnly = true },
    connectors = {
        { edge = "left",  type = "street_L", row = 6 },
        { edge = "right", type = "street_R", row = 6 },
    },
    facilities = { "market" },
    rows = {
        "  ########  ",
        " #        # ",
        " #  v  c  # ",
        " #        # ",
        " #        # ",
        "====....====",
    },
    legend = {
        ["#"] = { role = "WALL_PRIMARY", bg = 3 },
        ["="] = { role = "FLOOR",        bg = 3 },
        ["."] = { role = "PLATFORM",     bg = 3 },
        ["v"] = { role = "AIR", bg = 3, slot = "vendor" },
        ["c"] = { role = "AIR", bg = 3, slot = "chest" },
        [" "] = { role = "AIR", bg = 3 },
    },
}
```

### `SettlementSpec` & `EconomicNode`
```lua
local SettlementSpec = {
    id = "settle_10001_1",
    name = "Port Helios",
    bounds = { x0 = 92, y0 = 32, x1 = 158, y1 = 46 },
    centerX = 125 * 32,
    centerY = 40 * 32,
    factionId = "corporate",
    cultureTags = { "industrial", "order" },
    economyRole = "mining",     -- "mining" | "agri" | "tech" | "outpost" | "trade"
    facilities = { smelter = 1, market = 1, cargo_pad = 1, barracks = 1 },
    localDeposits = { ore = 0.85, fuel = 0.25 },
    tradeLinks = { "settle_10001_2", "0,0" }, -- Intra-planet & inter-planet IDs
    guardPosts = { { x = 96 * 32, y = 40 * 32 }, { x = 154 * 32, y = 40 * 32 } },
    dungeonPortals = { { id = "mine_deep_1", x = 148 * 32, y = 40 * 32 } },
    safeZone = { x0 = 88, y0 = 24, x1 = 162, y1 = 50 },
}

local EconomicNode = {
    settlementId = "settle_10001_1",
    lastSimTime = 0,
    stock = { ore = 120, refined_ore = 40, food = 18, fuel = 25 },
    prices = { ore = 0.82, refined_ore = 1.05, food = 1.48, fuel = 1.12 },
    activeCaravans = {},
}
```

---

## 4. Phased Implementation Roadmap

1. **Milestone 1 — Layered WorldGen Core & Pareto Worlds**:
   - `PlanetProfile` generator, isolated `Random.makeHash` seed sub-streams, chunked `SpriteBatch` rendering in `world_renderer.lua` for giant Pareto worlds, stratified auto-matching `Biomes` registry, and gravity-aware terrain/cave passes (keeping *Verdant Prime* and all tests 100% green).
2. **Milestone 2 — Connector Grammar Solver, Faction Palettes & Bounded Instances**:
   - Pure-Lua `src/world/grammar_solver.lua`, initial ~15 modular settlement/outpost/ruin/dungeon parts, 2–5 faction material palettes, `SettlementSpec` emission, and enterable handcrafted/generated dungeon instances via `WorldManager`.
3. **Milestone 3 — Real-Time Economy, Crafting & Faction Trade**:
   - `1 Hz` active-bubble `EconomySim` inside `ServerCore` driven directly by `SettlementSpec.facilities`, intra-planet & inter-planet trade routes, dynamic supply/demand prices, lazy catch-up on revisit, crafting stations, and 2–5 faction alliance standing.
4. **Milestone 4 — Living Ecosystems & Evolution**:
   - Wire future creature evolution, trophic food chains, and breeding directly into `world.regions`, `world.strata`, `world.settlementSafeZones`, and `world.planetProfile.resourceWealth.bio` with zero world-generator rewrites.
