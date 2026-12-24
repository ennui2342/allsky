<!--
DRAFT, NOT POSTED (2026-12-24). Mark decides (tm d6965140).
Patch: upstream/0001-Fix-latestthumbnail-redirect.patch, against indi-allsky
main 21c1ff1d (2026-12-22). Not carried on the Pi or in the web image: nothing
of ours uses /latestthumbnail.

To post, from a clone of aaronwmorris/indi-allsky at main:
  git switch -c fix/latest-thumbnail-redirect && git am <the patch>
  git push git@github.com:ennui2342/indi-allsky.git fix/latest-thumbnail-redirect
  gh pr create -R aaronwmorris/indi-allsky --head ennui2342:fix/latest-thumbnail-redirect
with the title and body below. Then record the PR in RUNBOOK and delete both files
once it's merged.
-->

# Fix /latestthumbnail redirect always failing with a 500

Every request to `/indi-allsky/latestthumbnail` fails with a 500:

```
TypeError: LatestThumbnailRedirect.getLatestImage() got an unexpected keyword argument 'night'
```

`LatestImageRedirect.dispatch_request()` passes `night=` to `getLatestImage()`, but the `LatestThumbnailRedirect` override doesn't accept it.

### Change

Accept `night` in the override, and filter on it when it's given, like the other redirects.

### Testing

Added `tests/flask/test_latest_thumbnail_redirect.py`, which requests the endpoint with no parameters, with `camera_id`, and with `night=1` and `night=0`. All four cases fail without the change and pass with it (Python 3.13, SQLite). I found the error on a web-only instance, but haven't run the fix on a live one.

### AI Assistance

The bug was found, and the change, test and this description written, with Claude (Anthropic's AI assistant).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
