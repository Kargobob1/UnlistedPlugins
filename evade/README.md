# ExEvade

An Unlisted plugin for Path of Exile 2 that walks or rolls your character out of attacks. It checks every way out for the
moment each hit lands and takes the one that costs the least. It works while you play yourself and together with a bot.

## Start

1. Put the folder `evade` into Unlisted's `PoE2/plugins` folder and switch the plugin on.
2. Switch the dodging of every other plugin off. Two plugins that dodge pull your character in two directions.
3. Play. "Dodge for me" is on from the start, with the style "Balanced".

**In Pinguu-Pilot:** open its page, go to **Fight > Safety** and switch **Step out of danger** off. That also ends its
dodge rolls. Everything else can stay on. If it still dodges, ExEvade tells you on the screen and on its page.

**With [ExOrb](../orbwalker/README.md):** press "Set up for me" on its page. It sets both plugins and lists what is left to
do in Pinguu-Pilot.

## How careful?

ExEvade works out how much life every attack takes from *your* character: first from the game's own data, then from the hits
you really took. That way it learns your armour and resistances.

| Hits | Take |
|---|---|
| Deadly | from 40% of your life, or more than you have left |
| Dangerous | from 15% |
| Medium | from 5% |
| Almost nothing | less |

| Style | Dodges |
|---|---|
| Careful | everything that takes 5% or more, the rest when it gets tight |
| Balanced | deadly hits always, all others when it gets tight |
| Greedy | deadly hits always, dangerous ones when it gets tight, nothing else |
| Own settings | what you choose on the tab "Fine tuning" |

"Tight" means that two such hits would leave you with less life than you want to keep.

**Fine tuning:** all rules in one place: which hits, which kinds of attacks and monsters, the limits, when it may roll and how
early it starts. Change something in a ready style and it becomes your own settings.

**Single attacks:** every attack you met, the hardest first. Set one to "Always" or "Never". That goes before all other rules.

## Good to know

- While it dodges, ExEvade holds the character so that no bot pulls the other way. It lets go as soon as you stand safe.
- Other plugins cannot drink in that moment, so it drinks your life flask itself. You can switch that off.
- It finishes your own attack first when there is still time to get out afterwards.
- **The Arbiter of Ash:** his fire lanes and falling bombs burn the whole arena except one place. ExEvade reads them from his
  effects and takes you there in time. While it does, the screen says "hands off": it cannot hold back your own keys, and a
  roll in the wrong direction can kill you at that moment.
- Some bosses hurt you up to two seconds after their attack is over. ExEvade learns when and keeps you out until then.
- It cannot save you from everything. Attacks without a known area are not dodged, and sometimes there is no way out in time.
- The damage of an attack that never hit you is an estimate and can be off by half, more with strong map modifiers.
- With another character or very different gear, press "Start over" on the tab "Single attacks" so that it learns again.
- It does nothing in towns and hideouts.
