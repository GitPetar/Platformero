# Bugs & Suspicious Logic Audit (v0.25.13)

## Fixed in v0.25.13
- [x] **Hot-loop `math.pow` in `Physics.getWorldLevelScale` (`physics.lua`)**: Memoized per-world level scale in O(1) with automatic invalidation.
- [x] **Floating platform active-bounce impulse under-counted downward velocity (`floating_platforms.lua`)**: Updated to exact `bMass * |launchVy - body.vy|` and converted `ipairs` to numeric loops.
- [x] **Player-only Hub tile-collision exemption & magic `/ 360` (`world_simulator.lua`)**: Removed `if not world.isHub` on kinetic collision damage and replaced `/ 360` with `/ Constants.HEAVY_LANDING_SPEED`.

## Fixed in v0.25.12
- [x] **Hidden `ENEMY_PROJ_MASS = 8` fallback & `ENEMY_*` constants (`constants.lua`, `projectiles.lua`, `enemy_ai.lua`, `enemy_spawner.lua`, `ai_perception.lua`, `ai_brain.lua`)**: Removed `ENEMY_PROJ_MASS` (now `BALLISTIC_MASS`) and renamed all `ENEMY_*` / `AI_ENEMY_*` constants to `CREATURE_*` / `AI_CREATURE_*`.
- [x] **Enemies couldn't body-collide or melee-bite Hub Guards (`enemy_ai.lua`)**: Extracted `resolveHostileBodyContact` and ran it symmetrically against both Player and `ctx.guards`.

## Fixed in v0.25.11
- [x] **Critical 60-FPS contact-damage meatgrinder (`enemy_ai.lua`, `creature.lua`)**: Body overlap previously dealt `enemy.shotEnergy` every frame with zero cooldown/Charge cost (exposed once Player `invuln` was removed). Now ONLY melee creatures bite on contact, strictly gated by `attackCd` (ticked in `Creature:tickTimers`) and `spendEnergy`.
- [x] **Piercing projectiles ignored `proj.pierce` on Player (`projectiles.lua`)**: Added `proj.hitIds[player]` and `return not proj.pierce` to `checkHitPlayer`, matching `checkHitEnemies` and `checkHitGuards`.
- [x] **Magic `180` ram speed, Omega ram exemption & 4 unused `require`s (`constants.lua`, `enemy_ai.lua`, `guard_ai.lua`, `grappling_hook.lua`, `smoke_and_tests.lua`)**: Cleaned up completely (`0` unused imports, `0` unused constants).

## Fixed in v0.25.10
- [x] **Player vs AI horizontal motor & air-slingshot asymmetry (`physics.lua`, `player_movement.lua`, `ai_controller.lua`)**: Extracted ONE `Physics.applyCreatureHorizontalMotor` so AI conserves mid-air slingshot velocity and obeys `recoilLockTimer` identically to Player.
- [x] **Missing `recoilLockTimer` on Enemies, Omega Boss & Neural Lab (`creature.lua`, `enemy_ai.lua`, `nn_trainer.lua`)**: Added canonical `Creature:computeGroundBraceImpulse()` & `Creature:applyRecoilImpulse()`, removed Omega Boss recoil exemption, added true energy-conserving recoil + `PROJECTILE_INHERIT_VELOCITY` to `nn_trainer.lua` (and removed its magic `32` damage floor), and fixed `PROJECTILE_INHERIT_VELOCITY` in `guard_ai.lua`.
- [x] **Raider `walkSpeedMult = 0.9` (`creatures.lua`)**: Set Raider `walkSpeedMult = 1.0` for strict 1:1 humanoid parity.

## Fixed in v0.25.9
- [x] **Artificial `COLLISION_DAMAGE_COOLDOWN` (`constants.lua`, `creature.lua`)**: Deleted `COLLISION_DAMAGE_COOLDOWN` (`0.16s`) and `collisionDamageCd` completely so back-to-back corner pinball impacts never swallow real kinetic energy.

## Fixed in v0.25.8
- [x] **Player-only post-hit invulnerability (`player_combat.lua`, `player_death.lua`, `creature.lua`)**: Removed `player.invuln = 0.65` and respawn `invuln = 1.0`; isolated spike-tile throttling into `self.hazardCooldown` (`HAZARD_TICK_COOLDOWN = 0.65s`) shared by all creatures so hazards never block bullets.
- [x] **Player-only collision cooldown (`player_combat.lua`, `creature.lua`)**: Moved `COLLISION_DAMAGE_COOLDOWN = 0.16s` into `Creature:takeCollisionDamage` and added unified `Creature:tickTimers(dt)`.
- [x] **Asymmetric `PLAYER_*` & `ENEMY_*` acceleration/geometry constants (`constants.lua`, `creatures.lua`, `ai_controller.lua`, `player_movement.lua`)**: Replaced all 11 `PLAYER_*` constants and legacy `ENEMY_GROUND/AIR/BOSS_ACCEL` with universal `CREATURE_*` / `HUMANOID_*` constants + justified per-species `groundAccelMult`.
- [x] **Hardcoded magic numbers in combat & movement (`creature.lua`, `guard_ai.lua`, `enemy_ai.lua`, `player_movement.lua`, `main.lua`)**: Hoisted `HIT_FLASH_DURATION`, `COLLISION_DAMAGE_COOLDOWN`, `HAZARD_TICK_COOLDOWN`, `HAZARD_REPULSION_X_RATIO`, `BODY_COLLISION_OVERLAP_RATIO`, `CREATURE_SLOW_SPEED_MULT`, `STIM_HEAL_FRACTION`, `MOTION_TRAIL_MIN_SPEED_SQ`, and `MOTION_TRAIL_LIFETIME` into `constants.lua`, and removed dead `ENEMY_GROUND_FRICTION` and `HAZARD_THREAT_DAMAGE`.

## Fixed in v0.25.7
- [x] **Universal Creature Hazard & Collision Symmetry**: Full-AABB hazard overlap in `Physics.moveAndCollide`, shared `Creature:applyHazardContact`, Omega Boss & Guard collision damage parity.
- [x] **Weighted Inventory (Anti-Hoarder Mass)**: Health Stims (`0.5 kg` each -> 1,000 stims = 500 kg, zero AR inflation) and inactive hotbar weapons weighed in physics mass.

## Open Suspicious Logic Items (Flagged for Your Decision)
1. **Jetpacks Paused (Deferred by Request)**:
   - On hold pending decision on whether to keep (and unify fuel) or remove Jetpacks.
2. **2-Humanoid Equal-Level TTK > 3.0s at Range (Deferred by Request)**:
   - Deferred for dedicated balance pass later.
3. **Loaner Gear Redesign (Deferred by Request)**:
   - Deferred for complete rethink later.
