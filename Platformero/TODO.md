# TODO

## Completed (v0.4.0)
- [x] Build Newtonian 2D physics helper (`src/world/physics_body.lua`) with mass, forces (`F = ma`), momentum impulses (`J / m`), gravity scaling, linear + quadratic aerodynamic drag, and ground acceleration/friction.
- [x] Upgrade `PhysicsCollision.moveAndCollide` with velocity `restitution` bouncing off walls, ceilings, floors, and catwalks.
- [x] Upgrade Grappling Hook to true pendulum rope physics (locked `ropeLength`, tangential swing pumping, winch reel/release, slingshot launch boost, and taut/slack catenary cable rendering).
- [x] Add armor-scaled player mass, momentum-preserving air steering, directional mass-scaled damage knockback + stun, weapon recoil impulses, blast shockwaves, bouncy grenades, bouncy loot drops, bouncy air-dragged particles, and per-archetype enemy mass/drag/restitution.
- [x] Expand `--test` unit tests to cover Newtonian impulses, aerodynamic drag, pendulum grapple swing/reel/slingshot, air momentum conservation, and damage knockback.

## Completed (v0.3.0)
- [x] Add dedicated Grappling Hook equipment slot (`equipped.grapple`), 4 procedural hook archetypes, Loaner Cable Hook, and Cargo/HUD integration.
- [x] Implement Grappling Hook flight, solid-tile latching across wrapping seams, pull/swing physics, jump-release boost, and rope rendering (`[F]` / MMB).
- [x] Reduce base walk speed (`175 px/s`), jump velocity (`390 px/s`), and dash speed (`520 px/s`), and tighten planet catwalk spacing to 2 tiles (`64 px`) to prevent soft-locks.
- [x] Refactor entire codebase into small, plain-English single-responsibility modules under `src/` with zero duplicated UI panels.
- [x] Expand `--test` suite to cover grappling hook mechanics and tuned movement constants.

## Future Ideas
- [ ] Optional grapple hook upgradeable winch perks (e.g., pulling small enemies or loot canisters).
- [ ] Visual grapple reticle indicator when aiming within hook range of a solid tile.
- [ ] Keybind remapping menu in Pause settings.
