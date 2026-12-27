function love.conf(t)
    t.identity = "starstrider_save"
    t.version = "11.5"
    t.window.title = "STARSTRIDER // Corporate Frontier"
    t.window.width = 1280
    t.window.height = 720
    t.window.minwidth = 960
    t.window.minheight = 540
    t.window.resizable = true
    t.window.vsync = 1

    for _, v in ipairs(arg or {}) do
        if v == "--test" or v == "--train" or v == "--distill" or v == "--patch-train"
            or (type(v) == "string" and (v:match("^%-%-train%-gens=%d+$") or v:match("^%-%-distill%-epochs=%d+$") or v:match("^%-%-patch%-train=%d+$"))) then
            t.modules.window = false
            t.modules.graphics = false
            t.modules.audio = false
            t.modules.sound = false
            t.console = false
            break
        end
    end
end
