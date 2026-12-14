ClanAOD DKP v0.5.0 - points only, NO gold bidding

WHAT'S NEW IN v0.5 (shift-click item linking fix)
- Shift-click an item now links it into the addon: click the loot box
  (Loot / Bid tab, Officer row) or the new Interest box, then shift-click
  the item in your bags/loot window. The full item link drops in.
  Works even if clicking your bags dropped edit-box focus, as long as
  the addon window is open and you are not typing in chat.
- Slash still works: /aoddkp loot [shift-click item],
  /aoddkp interest [shift-click item] ms note.
- Item links are clickable/hoverable (tooltip) in Current Loot,
  Loot Interest, and Loot History. Shift-click a displayed link to
  re-insert it into a link box or chat.
- Full item links survive guild sync (encoded) and history; interest
  no longer strips a link down to just [Item Name].
- All v0.4 features/UI, slash commands, sync, SavedVariables preserved.
  Upgrading keeps points/history.

INSTALL
1. Unzip. 2. Put ClanAODDKP folder in
   World of Warcraft\_forever_\Interface\AddOns\ClanAODDKP
   (no double folder). 3. /reload; enable on AddOns screen
   ("Load out of date AddOns" if prompted).
OPEN: /aoddkp (or /aod, or red minimap coin). /aoddkp help = commands.
LINK AN ITEM: Loot / Bid tab -> click loot or interest box ->
shift-click item -> Open Bidding / Post Interest.

RULES (unchanged)
Raid 10, on-time +2, boss +2, first kill +5. Min bid 5, increments 5,
cap 200 (GM-set), 10% decay. MS > Special > OS; OS pays 50%.
Standby: NO points, +bench priority; playing resets it.

HONEST LIMITS
- Lua syntax-checked; stubbed WoW-API tests pass outside game,
  including simulated shift-click insertion (ChatEdit_InsertLink and
  HandleModifiedItemClick paths), dedupe, focus-lost fallback,
  interest full-link parsing, LOOT sync encoding, award with link,
  clickable-link tooltip. NOT tested in WoW Forever - Rich's in-game
  shift-click is the real check.
- Interface 16001 carried over. Sync best-effort, no server; export backups.
- Professions/keys/attunements self-reported. Multiple-auctions flag is
  config only (one active auction at a time).
