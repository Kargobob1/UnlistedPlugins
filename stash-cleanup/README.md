# Stash Cleanup

Finds the worthless items in your stash and sells them to a vendor for gold.

1. Stand in a town, near the stash and a vendor. Stop any bot first.
2. Open the plugin page, choose the kinds of items. All stash tabs are read, also those in folders.
3. Press **Check**. You get two lists, Sell and Keep, with the reason for every item.
4. Click an item to move it to the other list. What you move to Keep is never sold, in later runs either.
5. Press **Sell**. **Stop** or the panic key ends the run at any time. Items of the list that are then still in your bag are in the next check again.

"Sell right after the check" skips steps 4 and 5.

## What counts as worthless

| Items | Rule |
| --- | --- |
| Uniques, gems, runes, soul cores, essences | Market price of the whole stack (poe.ninja, poe2scout) is below your limit |
| Magic and rare gear | No market price exists for these. The mods and their tiers give points; too few points = sell |
| Normal gear | Sold, unless the item level is high, the quality is above 20% or it has 3 or more sockets |
| Flasks and charms | Sold unless they have a price above your limit |
| Waystones | Sold below the tier you set |
| Jewels, tablets | Only with a market price below your limit, otherwise kept |

Always kept: unidentified, mirrored, fractured gear, bound and locked items, and everything whose price is missing, older than a day or from another league.
Never looked at: currency, quest items, relics.

The points are an estimate. Look through the Sell list before you press Sell.
