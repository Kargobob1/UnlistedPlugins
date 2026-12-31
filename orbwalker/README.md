# ExOrb

An orbwalker for Path of Exile 2 in Unlisted that fights with rotations written in Lua. Drop a file into the rotation
folder, pick it on the plugin's page, done. It works by hand and together with the standard Pinguu-Pilot: Pinguu's Map Bot
or Story bot walks, dodges, drinks and loots, ExOrb fights.

Before version 1.4.0 it was called Orbwalker. The folder still has that name, so your settings and rotations stay.

## Start

1. Put the folder `orbwalker` into Unlisted's `PoE2/plugins` folder and switch the plugin on.
2. Open its page and pick a rotation. "My skill bar" works for every character.
3. Hold the key "Walk and fight" (Mouse 5).

## Orbwalking

It works like an orbwalker in League of Legends. While you hold the key:

- An enemy is in reach and a skill is ready: your rotation uses it.
- The hit is out: the character walks to the cursor until the next skill is ready.
- No enemy in reach: it walks to the cursor.
- The cursor is on your character: it stands still and only fights. That gives the most hits.

It never runs after an enemy, you steer. With a second key, "Only fight", it never walks at all.

The tab "Walking" shows how the time between two skills is spent, with your own numbers:

| Setting | |
|---|---|
| Walk | how far it walks before the next skill, in percent of the skill's length. More = more walking, fewer hits. 0 = it walks only when no skill can be used or the game lets a walk end the swing |
| Wait after the hit | raise it when hits get lost |
| Send the next skill early | makes up for the ping. Switches itself off when the server does not take it |
| Stand still near the cursor | the zone around your character in which it does not walk |
| Follow the enemy I point at | for melee: walks up to that enemy and after it. Point past it or away from it to leave |

**Lock an enemy:** set a key for it on the tab "Fight". The enemy at the cursor gets a ring and comes first whenever it is
in reach, until it dies or you press the key again. While it is out of reach the others are fought.

## Hands free: you move, it casts

Set a key for **"Always" on and off** on the tab "Fight". One press and ExOrb uses your rotation on everything in reach
until you press it again. Nothing to hold, nothing to click. "Only fight" does the same while you hold it.

- It never walks and never follows an enemy. Walking, dodging, Blink and looting stay with you.
- With WASD movement you keep walking while it casts skills the game allows on the move.
- A left click goes first: it waits until you have picked the item up or opened the chest.
- With WASD a click on an enemy, a long press or a click while you walk does not hold it up.

A rotation can still contain a movement skill. If you want to use it yourself, leave it out of the rotation.

**Speed:** there is nothing to set. ExOrb measures how long each skill really takes, also when buffs change it, and sends the
next one so that it arrives when the last one ends. The small panel shows the "Pace", the time from one skill to the
next. With a skill you spam it should be close to the cast time in the tooltip. Keep "Send the next
skill early" on the tab "Walking" switched on.

## The small panel

- Move it: open the page "Layout" of Unlisted and drag it. The place is kept.
- Make it smaller: on the tab "Fight" pick "Only the essentials" and set the "Width". If the width does not change at once,
  switch ExOrb off and on.
- Hide it: switch "Small panel" off on the tab "Fight".

## Range

Rotations that use your whole skill bar, like "My skill bar", cast at enemies up to 45 cells away, about half a screen. Move
the slider "Range" on the tab "Fight" to change that, up to 120. Melee skills keep their own range. Lower it again if the
character starts to walk to enemies by itself. Rotations that name their skills set a `range` for each one in the file.

## Skills that do not go off

The game takes some skills only on an enemy, some only on the ground and some only with their key. ExOrb checks whether a
skill really started. If it did not, it tries the next way and stays with the one that works, for every class and weapon:

- **Aim:** the enemy, the ground under it, a corpse near it or yourself, whatever the skill allows.
- **Key:** the last way is the key on your skill bar. Put such a skill on a keyboard key, not on a mouse button and not on
  a combination like Ctrl+Q.
- **Glory, combo and charges:** a skill that needs them waits until you have enough.
- **Crossbows:** the ammunition is loaded first, then fired.
- **Channelled skills** are held for 1.5 seconds unless the rotation says otherwise.

A skill the game ignores is left out for a moment, so it does not hold up the others. The line "Does not go off" in the
overlay names skills for which no way has worked. The log says which way works.

Still something wrong? Fight a little, then press "Copy fight report" on the tab "Fight" and paste it where you ask for help.
It holds the last seconds of the fight and what ExOrb did, not your name.

## Spellslinger and other Invocations

An Invocation counts as used only when one of its stored uses is really gone. If nothing goes off, ExOrb tries the other
ways as described above. It is checked on the side, so your other skills go on meanwhile.

## With Pinguu-Pilot's Map Bot or Story bot

Open the tab **With Pinguu-Pilot** on ExOrb's page, choose what should play together with the bot and press
**Set up for me**:

| Choice | Fights | Dodges |
|---|---|---|
| ExOrb and ExEvade | ExOrb | the plugin [ExEvade](../evade/README.md) |
| Only ExOrb | ExOrb | Pinguu-Pilot |
| Only ExEvade | Pinguu-Pilot | the plugin ExEvade |

The button sets ExOrb and ExEvade. From then on ExOrb starts and stops together with Pinguu's bot. Unlisted does not let a
plugin change the settings of another one, so the page lists what you have to change in Pinguu-Pilot itself, once. Tick off
what you have done:

1. **Settings > Profiles**: type the name **ExOrb** and press **Copy the one in use**. A click on your old profile
   brings everything back.
2. For ExOrb, in **Fight > Skills**: press **New rotation**, add **one** attack of yours, open it, press **Add
   condition**, choose **My life >= %** and enter **500**. That never happens, so Pinguu never uses the attack. Do not
   leave the rotation empty: the Story bot would then use your skill bar. Delete all other rotations.
3. For ExOrb, in **Fight > Targets**: set **Fight from** to the same number as on ExOrb's page (both start
   at 10).
4. For ExEvade, in **Fight > Safety**: switch **Step out of danger** off.

After the first fights the page tells you whether it worked, or what Pinguu still does by itself. The menu names are those
of Pinguu-Pilot 6.

## Add or share a rotation

The tab "Own rotations" shows the folder (`PoE2/plugins/orbwalker/settings/exports`) and copies its path. Start the plugin
once so that Unlisted creates the folder; do not create it yourself. Every `.lua` file in it is loaded within two seconds,
also after you save a change. To share a rotation, send the file. File names: letters, digits, `-`, `_` and `.`, no spaces.

A file with a mistake is marked with the line and the reason, and the last version that worked goes on playing. Rotation
files cannot reach the game, your account or your files. They can only answer which skill comes next.

## Write a rotation

```lua
return {
    name = "My build",
    about = "Shown on the tab Fight.",
    author = "me",
    skills = {
        new_sunder = { range = 30 },
        infernal_cry = { range = 30, on = "me" },
    },
    next = function(me, enemy, rot)
        if me.ready("infernal_cry") and me.around(30) >= 6 then return { "infernal_cry", "new_sunder" } end
        return "new_sunder"
    end,
}
```

`next` is asked whenever the character is free. Return one skill id, a list (best first, the first usable one is cast) or
nil. Cooldown, mana, range and line of sight are checked for you. The ids are on the tab "Own rotations"; a click copies one.

| Option of a skill | |
|---|---|
| `range` | in cells, up to the edge of the enemy (40 if left out) |
| `on` | `"enemy"` (normal), `"ground"` (where the enemy stands), `"me"` or `"cursor"`. If the skill does not allow it, ExOrb takes what it allows |
| `set` | `1` or `2`: swap to this weapon set first |
| `hold` | seconds to hold a channelled skill (1.5 if left out); it follows the enemy |

`skills = "bar"` allows every skill on the skill bar, with the range from the tab "Fight". `me.bar()` then lists them.

| `me` | |
|---|---|
| `life`, `mana`, `shield` | percent |
| `idle`, `free` | seconds since your last skill started / since you can act again |
| `walks` | true while a bot plays |
| `has(id)`, `ready(id)`, `uses(id)`, `since(id)` | on this character / usable now / uses left / seconds since the last use |
| `buff(name)`, `buff_left(name)`, `stacks(name)` | your buffs, time in seconds |
| `around(cells)` | enemies near you |
| `bar()` | list of `{ id, name, is }`; `is.Attack`, `is.Warcry` and so on are the skill's types |

| `enemy` | |
|---|---|
| `name`, `rarity`, `boss`, `life`, `distance` | `boss` is also true for uniques; life in percent, distance in cells |
| `broken`, `sundered`, `sundered_left`, `unbreakable` | armour state |
| `buff(name)`, `buff_left(name)`, `stacks(name)` | its buffs and debuffs |
| `around(cells)` | other enemies near it |
| `casts(id)`, `recent(id, seconds, after)` | uses on it in total / in the last seconds, with `after` only since the last use of that skill |
| `loss(id)`, `hits_left(id)` | measured life per use in percent, and uses until it is dead (nil until measured) |
| `fight`, `memo` | seconds since first seen; a table of your own for this enemy |

| `rot` | |
|---|---|
| `now` | seconds |
| `best(a, b)` | tries both skills, then returns the one that does more damage per second, and remembers it |

Files are normal Luau with `math`, `table`, `string`, `bit32`, `pairs`, `pcall`, `print` (goes to the log) and so on.
Not available: `require`, `core`, metatables, coroutines and types after names (`local x: number`).

## Good to know

- Pinguu holds its fire in a few places, for example inside a shield in the story. ExOrb cannot see that and
  goes on fighting there.
- Holding a skill and swapping weapon sets are the least tested parts.
