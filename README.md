# mpv-subtitle-search

Lists every subtitle line of the episode in [mpv](https://mpv.io). Type to find a quote, or
pick a line you missed to hear it again.

![The list of subtitle lines over an episode, with the last spoken line marked](https://raw.githubusercontent.com/AzuredBlue/mpv-subtitle-search/media/screenshot.webp)

## Install

Tested with mpv 0.42 on Linux.

1. Put this folder into `scripts/` of the mpv config folder, `~/.config/mpv` or on Windows
   `%APPDATA%\mpv`. It must be called `mpv-subtitle-search`, because mpv names the script after it:

       git clone --single-branch https://github.com/AzuredBlue/mpv-subtitle-search ~/.config/mpv/scripts/mpv-subtitle-search

2. Choose a key in `input.conf`:

       Ctrl+f script-binding mpv_subtitle_search/search

It uses mpv's own list, or the menu of [expressive-osc](https://github.com/AzuredBlue/expressive-osc)
(in the picture) if you have it. There the list also follows the spoken line while the video plays.

## How it works

mpv only knows the subtitle lines it has already loaded, not the whole episode. An MKV file
usually has an index that says where each line is, so the script reads just those spots and gets
the whole track, without going through the video.

## Limits

- Streams, files other than MKV, and MKV files without such an index only list the lines mpv has
  loaded so far.
- Picture subtitles, as on Blu-rays and DVDs, have no text to search.

## Tests

    luajit tests/run.lua
