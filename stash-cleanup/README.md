# ExStash

Tidies up your whole stash with one button, and sells the worthless items to a vendor if you want.

## Tidy up

1. Stand next to your stash. Stop any bot first.
2. Open the plugin page and press **Tidy my stash**. You see all your tabs on one board, and every item moving to its place.
3. At the end the menu closes by itself for a moment so that the plugin can type in the new tab names. Leave the mouse and the keyboard alone until it is back.

Press it again whenever you like. What is in its place already is not touched, so later runs are short.

What it does:

- Everything that fits into a special tab (currency, maps, fragments and so on) goes in there first. Tablets and trial keys go into their pages of the Fragments/Tablets/Trials tab.
- The items in your bag are sorted in too. Switch off "Sort in the bag too" under Options to leave them alone.
- Lock places in your bag: open "Locked places" and click the picture of your bag to keep a single place, a 2x2 or a 4x4 block for yourself. Nothing is taken out of a locked place or put into it, and nothing in it is sold.
- A tab that is in order stays as it is. New items go next to their like, so a second run only takes a few moves.
- Split stacks are put together.
- Every normal tab gets the kinds of items that suit it: by your choice, by the affinities set in the game, by its name, by what is in it. The rest goes into one mixed tab.
- Inside a tab the items are in order, without gaps.
- Tabs whose name does not say what is in them get a new name, and special tabs get their affinities.
- It remembers what goes where, so the next run does the same.

Click a tab on the board to choose yourself what goes into it. **Forget all places** lets the plugin decide anew.

Good to know:

- The game does not allow new names for the free tabs, and the plugin does not rename tabs in folders.
- Unique tablets go onto the "Unique" page of the Fragments/Tablets/Trials tab. The game lists that page only after you opened it once. Until then they stay with your uniques; after opening it press **Forget all places**.
- Other plugins that go by tab names need the new names. Switch off "Name tabs after what is in them" if you want to keep yours.
- Quest items and locked items stay where they are.
- **Stop** or the panic key ends a run at any time. After **Stop** the item on the cursor is put down first.
- In a very full stash there is no room to sort. The plugin then says so and leaves the rest where it is.

## Sell junk

1. Stand in a town, near the stash and a vendor. Stop any bot first.
2. Open **Sell junk** on the plugin page, choose the kinds of items. All stash tabs are read, also those in folders.
3. Press **Check**. You get two lists, Sell and Keep, with the reason for every item.
4. Click an item to move it to the other list. What you move to Keep is never sold, in later runs either.
5. Press **Sell**. **Stop** or the panic key ends the run at any time. Items of the list that are then still in your bag are in the next check again.

"Sell right after the check" skips steps 4 and 5.

### What counts as worthless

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
