# Sample / demo food content (development & staging only)

`001_…` (Colombo / Kandy / Galle) and `002_…` (Jaffna) load demo restaurants, menu
items, categories and 31 licensed photos so the apps can be developed and tested against realistic
content. **It is not a migration, never runs automatically, and must never be
applied to the production database.**

| Safeguard | How |
|-----------|-----|
| Distinguishable | every row has `is_sample = TRUE`; ids start with `sample-`; images live under `sample/` in the bucket |
| Not shown in production | listing queries add `is_sample = FALSE` unless `ALLOW_SAMPLE_CONTENT=true` (default `false`); sample images 404 too |
| Never mixed with real data | no orders, payments, customers, drivers or financial records are inserted; restaurants have no owner account |
| Removable | `npm run sample:remove` deletes exactly the flagged rows (then `gcloud storage rm -r gs://<bucket>/sample/`) |
| Guarded | `npm run sample:apply` / `sample:remove` refuse to run with `NODE_ENV=production` |

```bash
# dev / staging only
npm run sample:apply          # insert demo content (all numbered files, idempotent)
ALLOW_SAMPLE_CONTENT=true npm run dev
npm run sample:remove         # take it out again
```

`images.manifest.json` records, for each image, the source page, licence and
author (Wikimedia Commons; 30 CC0, 1 public domain, so no attribution is required);
the same data is stored in `media_assets`.

Images are **not** in git: they are objects in the private GCS bucket
(`GCS_BUCKET`). To add or change content in any environment, edit the database
rows (and register new objects in `media_assets`); no app code changes.
