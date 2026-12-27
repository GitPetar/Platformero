-- =============================================================================
-- BUILD FLAGS (src/config/build_flags.lua)
-- Build-time feature toggles. Flip ENABLE_TEST_ARENA to false for release builds
-- to remove the Test Arena button from the Main Menu and disable Test Arena entry.
-- =============================================================================

local BuildFlags = {}

-- Set to false for production / release builds; true for dev / testing builds.
BuildFlags.ENABLE_TEST_ARENA = true

return BuildFlags
