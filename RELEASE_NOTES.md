### ✨ New Features & Improvements
* **Italian Localization:** Added full **Italian** translation support across the app!
* **Skill-Specific Feature Toggles:** Added a new **Skill-Specific Features** section in Functionality Settings with opt-in toggles (off by default) for musician/vocalist tools, keeping the default interface uncluttered for all performers. These settings are also included in Backup & Restore.
* **Song Lyrics & Full-Screen Viewer:** Added **Lyrics** as a new inline text media type with a dedicated full-screen lyrics viewer, sharing/backup support, and optional lyrics lookup via `lrclib.net`.
* **Semitone Transposition:** Added an optional per-piece semitone transposition field (`-24` to `+24`) using a scroll-wheel picker, with a badge displayed on piece cards and detail screens when set.
* **MusicBrainz Cover Art Search:** Added optional recording search via MusicBrainz in the piece editor to quickly fetch and apply cover art.

### 🐛 Bug Fixes & UX Improvements
* **Per-Media Playback Settings:** Audio and video speed/pitch settings are now saved per individual media item (with automatic fallback to legacy piece-level settings), and shared audio player settings no longer leak across different audio tracks in the same piece.
* **Saved Quick Filters on Tag Rename:** Fixed an issue where renaming a tag or tag group in Tagging Management broke active filters and saved quick filters by leaving stale tag names in preferences.
