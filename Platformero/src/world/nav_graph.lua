-- =============================================================================
-- PLATFORM NAVIGATION GRAPH (src/world/nav_graph.lua — v0.24.4 AI Chunk 5)
-- Pre-bakes lightweight walkable platform spans (solid tiles, catwalks, and
-- real-physics floating platforms) into a chunk-indexed directed graph with
-- typed traversal edges ("walk", "jump", "drop", "drop_through", "grapple")
-- so ground and gear-equipped AI can hunt vertically across Giant Trees,
-- Floating Platforms, and multi-tier caverns on a cylindrically wrapping planet.
-- =============================================================================

local Constants = require("src.config.constants")
local WorldGrid = require("src.world.world_grid")

local NavGraph = {}

local function isWalkableSupport(world, tx, ty)
    if ty <= 1 or ty >= world.H then
        return false
    end
    if WorldGrid.isHazard(world, tx, ty) then
        return false
    end
    if not (WorldGrid.isSolid(world, tx, ty) or WorldGrid.isPlatform(world, tx, ty)) then
        return false
    end
    -- Require 2 tiles of vertical clearance above the surface for standing creatures
    if WorldGrid.isSolid(world, tx, ty - 1) or WorldGrid.isSolid(world, tx, ty - 2) then
        return false
    end
    if WorldGrid.isHazard(world, tx, ty - 1) then
        return false
    end
    return true
end

local function clampChunkIndex(chunk, numChunks, noWrap)
    if noWrap then
        if chunk < 0 then return 0 elseif chunk >= numChunks then return numChunks - 1 else return chunk end
    end
    return chunk % numChunks
end

local function clampHorizontalOnNode(graphOrWorld, node, refX)
    local w = (graphOrWorld and graphOrWorld.world) or graphOrWorld
    local spanW = WorldGrid.shortestHorizontalDistance(node.x2, node.x1, w)
    if spanW < 0 then
        spanW = 0
    end
    local rel = WorldGrid.shortestHorizontalDistance(refX, node.x1, w)
    if rel < 0 then
        return node.x1
    elseif rel > spanW then
        return node.x2
    end
    return WorldGrid.wrapPixelX(node.x1 + rel, w)
end

-- Finds closest point pair (ax on nodeA, bx on nodeB) and horizontal distance between them.
local function closestHorizontalPair(graphOrWorld, nodeA, nodeB)
    local w = (graphOrWorld and graphOrWorld.world) or graphOrWorld
    local ax = clampHorizontalOnNode(graphOrWorld, nodeA, nodeB.cx)
    local bx = clampHorizontalOnNode(graphOrWorld, nodeB, ax)
    ax = clampHorizontalOnNode(graphOrWorld, nodeA, bx)
    local hDist = math.abs(WorldGrid.shortestHorizontalDistance(bx, ax, w))
    return ax, bx, hDist
end

-- Searches for a hookable grapple anchor (solid wall, TREE_TRUNK, GRAPPLE_BG, or ledge lip)
-- near the destination platform or along the vertical climb corridor.
local function findClimbAnchor(world, takeoffX, takeoffY, landX, landY)
    local tilePx = world.TILE or Constants.TILE_SIZE
    local dx = WorldGrid.shortestHorizontalDistance(landX, takeoffX, world)
    local dy = landY - takeoffY
    local samples = 6
    for i = samples, 1, -1 do
        local t = i / samples
        local px = WorldGrid.wrapPixelX(takeoffX + dx * t, world)
        local py = takeoffY + dy * t - tilePx * 0.5
        local tx = math.floor(px / tilePx)
        local ty = math.floor(py / tilePx)
        for oy = -1, 1 do
            for ox = -1, 1 do
                local ntx, nty = tx + ox, ty + oy
                local mode = WorldGrid.getGrappleMode(world, ntx, nty)
                if mode == "retract" then
                    return WorldGrid.wrapPixelX((ntx + 0.5) * tilePx, world), (nty + 0.5) * tilePx
                elseif WorldGrid.isSolid(world, ntx, nty) and not WorldGrid.isSolid(world, ntx, nty - 1) then
                    -- Aim just above exposed solid ledge top so weighted hooks arc OVER walls & snag!
                    return WorldGrid.wrapPixelX((ntx + 0.5) * tilePx, world), (nty - 0.35) * tilePx
                end
            end
        end
    end
    return nil, nil
end

local function addNodeToChunks(graph, node)
    local chunkPx = graph.chunkWidthPx
    local c1 = clampChunkIndex(math.floor(node.x1 / chunkPx), graph.numChunks, graph.noWrap)
    local c2 = clampChunkIndex(math.floor(node.x2 / chunkPx), graph.numChunks, graph.noWrap)
    local b1 = graph.byChunk[c1]
    b1[#b1 + 1] = node
    if c2 ~= c1 then
        local b2 = graph.byChunk[c2]
        b2[#b2 + 1] = node
    end
end

-- Builds and caches the pre-baked platform navigation graph for `world`.
function NavGraph.build(world)
    local tilePx = (world and world.TILE) or Constants.TILE_SIZE
    local W = (world and world.W) or Constants.WORLD_WIDTH_TILES
    local H = (world and world.H) or Constants.WORLD_HEIGHT_TILES
    local chunkTiles = Constants.NAV_CHUNK_TILES
    local numChunks = math.max(1, math.ceil(W / chunkTiles))

    local graph = {
        world = world,
        noWrap = (world and world.noWrap) and true or false,
        nodes = {},
        byChunk = {},
        numChunks = numChunks,
        chunkWidthPx = chunkTiles * tilePx,
        tileSize = tilePx,
        worldW = W,
        worldH = H,
        edgeCount = 0,
    }
    for c = 0, numChunks - 1 do
        graph.byChunk[c] = {}
    end

    if not world or not world.tiles then
        return graph
    end

    -- 1. Extract maximal contiguous walkable spans per row (split at NAV_MAX_SPAN_TILES)
    local maxSpan = Constants.NAV_MAX_SPAN_TILES
    for ty = 2, H - 1 do
        local tx = 0
        while tx < W do
            if isWalkableSupport(world, tx, ty) then
                local startX = tx
                local catwalkCount = 0
                local spanLen = 0
                while tx < W and spanLen < maxSpan and isWalkableSupport(world, tx, ty) do
                    if WorldGrid.isPlatform(world, tx, ty) then
                        catwalkCount = catwalkCount + 1
                    end
                    tx = tx + 1
                    spanLen = spanLen + 1
                end
                local endX = tx - 1
                local x1 = startX * tilePx + 4
                local x2 = (endX + 1) * tilePx - 4
                if x2 < x1 then x2 = x1 end
                local id = #graph.nodes + 1
                local node = {
                    id = id,
                    x1 = x1,
                    x2 = x2,
                    cx = (x1 + x2) * 0.5,
                    y = ty * tilePx,
                    ty = ty,
                    isCatwalk = (catwalkCount * 2 >= spanLen),
                    isFloating = false,
                    plat = nil,
                    edges = {},
                }
                graph.nodes[id] = node
                addNodeToChunks(graph, node)
            else
                tx = tx + 1
            end
        end
    end

    -- 2. Register real-physics Floating Platforms as traversable nodes
    if world.floatingPlatforms then
        for _, plat in ipairs(world.floatingPlatforms) do
            local halfW = (plat.w or Constants.FLOAT_PLAT_WIDTH) * 0.5
            local x1 = WorldGrid.wrapPixelX((plat.homeX or plat.x) - halfW + 4, world)
            local x2 = WorldGrid.wrapPixelX((plat.homeX or plat.x) + halfW - 4, world)
            local id = #graph.nodes + 1
            local node = {
                id = id,
                x1 = x1,
                x2 = x2,
                cx = WorldGrid.wrapPixelX(plat.homeX or plat.x, world),
                y = plat.homeY or plat.y,
                ty = math.floor((plat.homeY or plat.y) / tilePx),
                isCatwalk = true,
                isFloating = true,
                plat = plat,
                edges = {},
            }
            graph.nodes[id] = node
            addNodeToChunks(graph, node)
        end
    end

    -- 3. Pre-bake typed traversal edges using spatial chunk neighborhood
    local maxJumpUp = Constants.NAV_MAX_JUMP_UP_PX
    local maxJumpHoriz = Constants.NAV_MAX_JUMP_HORIZ_PX
    local maxDrop = Constants.NAV_MAX_DROP_PX
    local maxDropHoriz = Constants.NAV_MAX_DROP_HORIZ_PX
    local maxGrappleUp = Constants.NAV_MAX_GRAPPLE_UP_PX
    local maxGrappleHoriz = Constants.NAV_MAX_GRAPPLE_HORIZ_PX
    local seen = {}

    for _, nodeA in ipairs(graph.nodes) do
        local centerChunk = clampChunkIndex(math.floor(nodeA.cx / graph.chunkWidthPx), numChunks, graph.noWrap)
        -- Clear per-node dedup scratch via nodeA.id stamp
        local stamp = nodeA.id
        for offset = -1, 1 do
            local rawC = centerChunk + offset
            local skip = graph.noWrap and (rawC < 0 or rawC >= numChunks)
            if not skip then
                local c = graph.noWrap and rawC or (rawC % numChunks)
                local bucket = graph.byChunk[c]
                for _, nodeB in ipairs(bucket) do
                    if nodeB.id ~= nodeA.id and seen[nodeB.id] ~= stamp then
                        seen[nodeB.id] = stamp
                        local dy = nodeB.y - nodeA.y -- negative = climb up, positive = drop down
                        if dy >= -maxGrappleUp and dy <= maxDrop then
                            local ax, bx, hDist = closestHorizontalPair(graph, nodeA, nodeB)
                            local edgeKind = nil
                            local cost = hDist + math.abs(dy)
                            local anchorX, anchorY = nil, nil

                            if hDist <= tilePx * 1.25 and math.abs(dy) <= tilePx then
                                edgeKind = "walk"
                                cost = math.max(8, hDist + math.abs(dy) * 0.8)
                            elseif nodeA.isCatwalk and dy >= tilePx * 0.75 and dy <= maxDrop and hDist <= tilePx * 0.75 then
                                edgeKind = "drop_through"
                                cost = dy * 0.85 + 16
                            elseif dy > 0 and dy <= maxDrop and hDist <= maxDropHoriz then
                                edgeKind = "drop"
                                cost = hDist + dy * 0.9 + 20
                            elseif dy >= -maxJumpUp and dy <= maxDrop and hDist <= maxJumpHoriz then
                                edgeKind = "jump"
                                cost = hDist + math.abs(dy) * 1.35 + 32
                            elseif dy < -maxJumpUp and dy >= -maxGrappleUp and hDist <= maxGrappleHoriz then
                                anchorX, anchorY = findClimbAnchor(world, ax, nodeA.y, bx, nodeB.y)
                                edgeKind = "grapple"
                                cost = hDist + math.abs(dy) * 1.6 + 64
                            end

                            if edgeKind then
                                nodeA.edges[#nodeA.edges + 1] = {
                                    to = nodeB.id,
                                    kind = edgeKind,
                                    takeoffX = ax,
                                    landX = bx,
                                    dy = dy,
                                    cost = cost,
                                    anchorX = anchorX,
                                    anchorY = anchorY,
                                }
                                graph.edgeCount = graph.edgeCount + 1
                            end
                        end
                    end
                end
            end
        end
    end

    return graph
end

-- Lazily ensures `world.navGraph` exists (useful for synthetic test worlds).
function NavGraph.ensure(world)
    if not world then return nil end
    if not world.navGraph then
        world.navGraph = NavGraph.build(world)
    end
    return world.navGraph
end

-- Returns the nearest platform node to world position (px, py).
function NavGraph.findNearestNode(graph, px, py)
    if not graph or not graph.nodes or #graph.nodes == 0 then
        return nil
    end
    local w = graph.world
    local wx = WorldGrid.wrapPixelX(px or 0, w)
    local chunk = clampChunkIndex(math.floor(wx / graph.chunkWidthPx), graph.numChunks, graph.noWrap)
    local bestNode = nil
    local bestScore = math.huge

    for offset = -1, 1 do
        local rawC = chunk + offset
        local skip = graph.noWrap and (rawC < 0 or rawC >= graph.numChunks)
        local bucket = (not skip) and graph.byChunk[graph.noWrap and rawC or (rawC % graph.numChunks)] or nil
        if bucket then
            for _, node in ipairs(bucket) do
                local ny = (node.isFloating and node.plat) and node.plat.y or node.y
                local clampedX = clampHorizontalOnNode(graph, node, wx)
                local hDist = math.abs(WorldGrid.shortestHorizontalDistance(wx, clampedX, w))
                local vDist = math.abs((py or 0) - ny)
                -- Prefer platforms directly beneath or at the actor's feet
                local score = hDist + vDist * 1.4
                if score < bestScore then
                    bestScore = score
                    bestNode = node
                end
            end
        end
    end
    return bestNode
end

local function edgeAllowed(edge, caps)
    if not caps then
        return edge.kind ~= "grapple"
    end
    if edge.kind == "walk" then
        return true
    elseif edge.kind == "drop" or edge.kind == "drop_through" then
        return caps.canDrop ~= false
    elseif edge.kind == "jump" then
        if caps.canJump == false then
            return false
        end
        if caps.maxJumpUp and (-edge.dy) > caps.maxJumpUp then
            return false
        end
        return true
    elseif edge.kind == "grapple" then
        return caps.canGrapple == true
    end
    return false
end

-- Bounded A* search from (startX, startY) to (goalX, goalY) respecting creature capabilities.
-- Returns `{ startNode, goalNode, edges = { edge1, edge2, ... } }` or nil if unreachable/same node.
function NavGraph.findPath(graph, startX, startY, goalX, goalY, caps)
    if not graph or not graph.nodes or #graph.nodes == 0 then
        return nil
    end
    local startNode = NavGraph.findNearestNode(graph, startX, startY)
    local goalNode = NavGraph.findNearestNode(graph, goalX, goalY)
    if not startNode or not goalNode or startNode.id == goalNode.id then
        return nil
    end

    local w = graph.world
    local open = { startNode.id }
    local inOpen = { [startNode.id] = true }
    local closed = {}
    local gScore = { [startNode.id] = 0 }
    local fScore = { [startNode.id] = math.abs(WorldGrid.shortestHorizontalDistance(goalNode.cx, startNode.cx, w)) + math.abs(goalNode.y - startNode.y) }
    local cameFromNode = {}
    local cameFromEdge = {}

    local expansions = 0
    local maxExpansions = Constants.NAV_MAX_ASTAR_EXPANSIONS

    while #open > 0 and expansions < maxExpansions do
        local bestIdx = 1
        local bestId = open[1]
        local bestF = fScore[bestId] or math.huge
        for i = 2, #open do
            local nid = open[i]
            local f = fScore[nid] or math.huge
            if f < bestF then
                bestF = f
                bestId = nid
                bestIdx = i
            end
        end

        if bestId == goalNode.id then
            local revEdges = {}
            local cur = bestId
            while cameFromEdge[cur] do
                revEdges[#revEdges + 1] = cameFromEdge[cur]
                cur = cameFromNode[cur]
            end
            local edges = {}
            for i = #revEdges, 1, -1 do
                edges[#edges + 1] = revEdges[i]
            end
            return {
                startNode = startNode,
                goalNode = goalNode,
                edges = edges,
            }
        end

        table.remove(open, bestIdx)
        inOpen[bestId] = nil
        closed[bestId] = true
        expansions = expansions + 1

        local curNode = graph.nodes[bestId]
        local curG = gScore[bestId] or 0
        for _, edge in ipairs(curNode.edges) do
            local nextId = edge.to
            if not closed[nextId] and edgeAllowed(edge, caps) then
                local tentativeG = curG + edge.cost
                if tentativeG < (gScore[nextId] or math.huge) then
                    cameFromNode[nextId] = bestId
                    cameFromEdge[nextId] = edge
                    gScore[nextId] = tentativeG
                    local nextNode = graph.nodes[nextId]
                    local h = math.abs(WorldGrid.shortestHorizontalDistance(goalNode.cx, nextNode.cx, w)) + math.abs(goalNode.y - nextNode.y)
                    fScore[nextId] = tentativeG + h
                    if not inOpen[nextId] then
                        open[#open + 1] = nextId
                        inOpen[nextId] = true
                    end
                end
            end
        end
    end

    return nil
end

return NavGraph
