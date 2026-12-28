# BG Check

**Is this player worth inviting? Should you fight them alone?** BG Check answers in one look.

Inspect a player, mouse over them, or right-click and choose BG Check. The addon reads their lifetime battleground statistics from the game. It compares them with level 60 players of the same class, region and faction.

## Player panel
- **Verdict:** Carry, Solid, Average, Weak or New
- **Per map:** wins, losses, win rate, killing blows, honorable kills, kills per death, objectives and role
- **Insights:** who drives wins and who gets carried, fight style, 1v1 record, best map, PvP gear
- **Advice:** invite or not for your side, how to treat them as an enemy
- **Compare:** your own numbers next to theirs

## In battlegrounds
- **Team overview:** both teams in one table, with everyone's PvP rank and your record with and against each player
- **Recap:** your result against your own average, role, marks and win streak

## Tooltip
Two short lines on every player: verdict, style and win rate on the current map.

## Commands
- `/bgc` your target, or yourself
- `/bgc First Last` a player by name
- `/bgc team` team overview
- `/bgc recap` last battleground
- `/bgc tip` tooltip on or off
- `/bgc minimap` minimap button on or off
- `/bgc share` helping to find new players on or off

## Good to know
- Works on both factions, in Europe and America. Gear needs an inspect, so it is shown for your own faction only.
- The numbers of both teams come from lists of public statistics that ship with the addon: a new version comes out every day, and every player is read again at least every 3 days. Your own side is also read live when it is near you; the newer reading counts.
- "No data" means someone is new or has not been found yet.
- The game stores lifetime totals only, so old games count as much as new ones.
- "% of best gear" for your own character needs Forever Leveling BiS (optional).

## Data and privacy
- Player statistics: Blizzard Entertainment, World of Warcraft API. Lists older than 30 days are not shown.
- To find players who are missing from the lists, the addon notes the names of players and guilds you meet or see writing in public chat (never what they write) and passes them on to BG Check users in your group and guild. Names only, nothing about you. `/bgc share` turns it off.
- To have your character left out, open an issue on GitHub (dariogentiletti/bgcheck) or ask in the comments.

BG Check is a fan project, not affiliated with or endorsed by Blizzard Entertainment.
