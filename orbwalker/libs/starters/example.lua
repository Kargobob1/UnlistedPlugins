return [==[
return {
    name = "Example: Fireball",
    about = "Flame Wall in front of rares and bosses, then Fireball.",
    author = "you",

    skills = {
        fireball = { range = 50 },
        flame_wall = { range = 40, on = "ground" },
    },

    next = function(me, enemy, rot)
        local big = enemy.rarity == "rare" or enemy.boss
        if big and me.since("flame_wall") > 6 then return { "flame_wall", "fireball" } end
        return "fireball"
    end,
}
]==]
