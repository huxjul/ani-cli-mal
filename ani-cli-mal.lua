-- ani-cli MAL plugin: writes the furthest watched percentage of the episode to the file ani-cli passes in
local out = mp.get_opt("aniclimal-file")
if not out then return end

local best = -1
mp.observe_property("percent-pos", "number", function(_, p)
    if not p or math.floor(p) <= best then return end
    best = math.floor(p)
    local f = io.open(out, "w")
    if f then
        f:write(best)
        f:close()
    end
end)
