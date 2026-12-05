<!--
POSTED 2026-11-18: https://github.com/aaronwmorris/indi-allsky/pull/3349
(branch ennui2342:fix/syncapi-mkdir-race, commit a0406ce). Upstream PR against aaronwmorris/indi-allsky main.
Commit a0406ce on branch fix/syncapi-mkdir-race in the scratchpad clone
(branched from origin/main f13e6a10); patch saved alongside as
0001-SyncAPI-don-t-fail-uploads-when-two-requests-create-.patch.
To post: push the branch to the fork (ennui2342/indi-allsky) and open the PR
with the title and body below.
Local mitigation meanwhile: the Pi runs UPLOAD_WORKERS=1 (2026-11-18).
-->

# Title

SyncAPI: don't fail uploads when two requests create the same folder

# Body

With more than one upload worker, SyncAPI uploads occasionally fail with a 500 on the remote server, and the file never arrives.

The SyncAPI views create the date, day/night, hour and thumbnail folders with `if not folder.exists(): folder.mkdir(...)`. When two uploads for a new folder arrive together, both can pass the `exists()` check, and the second `mkdir` raises `FileExistsError`:

```
Exception on /indi-allsky/sync/v1/image [PUT]
  File "indi_allsky/flask/syncapi_views.py", line 574, in getImageFolder
    day_folder.mkdir(mode=0o755, parents=True)
FileExistsError: [Errno 17] File exists: '.../exposures/20261118/night'
```

The client logs `Tranfer failure: Sync error: 500` and marks the task failed. There is no retry, so the image is missing on the remote server. It can happen at every new hour folder and at each day/night change.

### Change

Pass `exist_ok=True` to the four `mkdir` calls in `syncapi_views.py`: the video date folder, the image day/night folder, the hour folder and the thumbnail folder. The `exists()` checks are kept, so behaviour is unchanged when there is no race.

### Testing

- Seen in production: remote web-only instance (this repo's `Dockerfile.gunicorn`, gunicorn gthread workers) with a Pi 4 local server at `UPLOAD_WORKERS` = 2. The first upload into a new night folder failed as above while a thumbnail upload created the same folder.
- Reproduced the pattern outside indi-allsky: 8 threads running the same `if not exists(): mkdir(parents=True)` on a new path, 200 trials. Without `exist_ok`, every trial had at least one thread fail; with `exist_ok=True`, none did.
- `python -m py_compile` on the changed file.

### AI Assistance

I found this, and wrote the change and this description, with Claude (Anthropic's AI assistant), on my own setup. I've reviewed the change.
