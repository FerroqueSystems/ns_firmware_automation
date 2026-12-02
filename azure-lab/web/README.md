# Driftwood Ale Works backend

`site/` is a copy of `site/` from
[FerroqueSystems/driftwood-ale-works-web](https://github.com/FerroqueSystems/driftwood-ale-works-web) (MIT),
without `staticwebapp.config.json`. `driftwood.conf.tftpl` reproduces that file's headers, caching, 404 page and
extensionless URLs in Apache.

The web servers clone `site/` from this repo at first boot (`web_content_repo` / `web_content_ref`). To publish
a change, merge it to `main`, then on each web server run:

```bash
sudo /usr/local/sbin/driftwood-sync
```
