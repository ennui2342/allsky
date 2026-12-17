<!--
POSTED 2026-12-17: https://github.com/aaronwmorris/indi-allsky/pull/3414
(branch ennui2342:fix/upload-sync-daydate, commit cf9280a3).
Patch: 0001-upload_sync-send-dayDate-with-SyncAPI-images.patch
(made against main as of 2026-12-17, which still has the bug; also applies to
the Pi's checkout, where it is NOT applied).
-->

# Title

upload_sync: send dayDate with SyncAPI images

# Body

`misc/upload_sync.py sync` can't re-send missed images over SyncAPI. Every image fails with a 500, because the remote `addImage()` reads `metadata['dayDate']` and the script doesn't send it:

```
KeyError: 'dayDate'
```

Thumbnails, panoramas, videos, keograms and star trails already include `dayDate` and upload normally.

### Change

Add `dayDate` to the SyncAPI image metadata, in the same format as the other types.

### Testing

Local server on a Pi 4, remote web-only instance. Before the change, every missed image failed with the 500 above. With it, the missed images from three days uploaded.

### AI Assistance

I found this, and wrote the change and this description, with Claude (Anthropic's AI assistant), on my own setup.
