# MultiBot Quest Progress

A WoW 3.3.5a (Interface 30300) addon that shows party bot quest status and collectible item progress using [MultiBot Bridge](https://github.com/Wishmaster117/mod-multibot-bridge).

- Hover a tracked quest title in Questie or the Blizzard tracker to see responding party bots and their progress. Blizzard Quest Log rows also support hover.
- Select a quest in the Blizzard Quest Log to open the scrollable party progress panel. Its **Close** button dismisses it until you reopen the log.
- Item rows compare bot bag counts with the quantities in your quest log. They are not direct server objective counters. Kill and interaction counts are unavailable.

## Installation

Copy `MultiBotQuestProgress.lua` and `MultiBotQuestProgress.toc` into `Interface/AddOns/MultiBotQuestProgress` in your Wrath client. Enable **MultiBot Quest Progress** at character selection. The realm needs MultiBot Bridge with quest log and inventory support. Questie-335 is optional and helps identify item objectives by item ID.

The addon requests data on demand and reuses it for up to 10 seconds. It does not require changes to Questie or BetterLKFrames.

## Screenshots

**Quest Log party progress panel**

![Collecting Memories in the Quest Log with progress for two party bots](docs/screenshots/quest-log.png)

**Questie tracker tooltip**

![Questie tooltip showing bot quest status and Miners' Union Card counts](docs/screenshots/tracker-tooltip.png)
