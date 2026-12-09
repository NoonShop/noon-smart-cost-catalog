"""One-off probe: can a plain visitor (no seller account) read a Noon product page's offers?
Prints only public facts: HTTP status, page size, and any offers found (seller + price)."""
import json, re, sys, urllib.request

def walk(o, path=''):
    if isinstance(o, dict):
        for k, v in o.items():
            yield path + '/' + k, k, v
            yield from walk(v, path + '/' + k)
    elif isinstance(o, list):
        for i, v in enumerate(o[:50]):
            yield from walk(v, f'{path}[{i}]')

for url in sys.argv[1:]:
    try:
        from curl_cffi import requests as cr   # looks like a real Chrome to the site (TLS + HTTP/2)
        r = cr.get(url, impersonate='chrome', timeout=30, headers={'Accept-Language': 'en-US,en;q=0.9'})
        status, html = r.status_code, r.text
    except Exception as e:
        print(url[-40:], 'ERROR', type(e).__name__, str(e)[:120]); continue
    print('=' * 60); print(url[-40:], 'HTTP', status, 'bytes', len(html))
    print('captcha/block words:', [w for w in ('captcha', 'Access Denied', 'akamai', 'challenge') if w.lower() in html.lower()])
    blobs = re.findall(r'<script[^>]*>(\s*[\[{].*?)</script>', html, re.S)
    nd = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    print('json script blocks:', len(blobs), '__NEXT_DATA__:', bool(nd))
    for b in ([nd.group(1)] if nd else []) + blobs:
        try: data = json.loads(b)
        except Exception: continue
        for p, k, v in walk(data):
            if k in ('offers', 'otherOffers', 'other_offers') and isinstance(v, list) and v:
                print('offers at', p, 'count', len(v))
                for o in v[:10]:
                    if isinstance(o, dict):
                        print('  ', {x: o.get(x) for x in ('store_name', 'seller_name', 'partner_name', 'price', 'sale_price', 'is_buybox', 'is_bestseller', 'offer_code') if x in o} or list(o)[:15])
    for m in re.findall(r'(?:store_name|seller_name|partner_name)"\s*:\s*"([^"]{1,60})"', html)[:10]:
        print('seller name in page:', m)
