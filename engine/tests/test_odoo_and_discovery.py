import pytest

from noon_catalog.discovery import discover, normalize_name, render_summary
from noon_catalog.odoo_client import READ_ONLY_METHODS, OdooClient, OdooConfig, OdooError, ReadOnlyViolation
from tests.fake_odoo import FakeOdoo

TEAM = ["عبدالله الوراقي", "حسين شوقي", "اسلام ثروت", "اسامة جندي", "احمد التراس"]


def client_for(version=(17, 0), key="secret-key", protocol="auto"):
    fake = FakeOdoo(version=version)
    cfg = OdooConfig(url="https://example.odoo.com/", db="prod", login="api@x", api_key=key, protocol=protocol)
    return OdooClient(cfg, session=fake), fake


# ---------------------------------------------------------------- client
@pytest.mark.parametrize("version,expected", [((17, 0), "jsonrpc"), ((18, 0), "jsonrpc"), ((19, 0), "json2")])
def test_protocol_follows_version(version, expected):
    client, _ = client_for(version)
    client.connect()
    assert client.protocol == expected
    assert client.call("res.users", "search_count", domain=[]) == 4   # archived user hidden


def test_bad_key_fails_cleanly_and_never_leaks_key():
    for version in ((17, 0), (19, 0)):
        client, _ = client_for(version, key="WRONG-KEY-123")
        with pytest.raises(OdooError) as exc:
            client.connect()
        assert "WRONG-KEY-123" not in str(exc.value)
    assert "WRONG" not in repr(OdooConfig("u", "d", "l", "WRONG-KEY-123"))


@pytest.mark.parametrize("method", ["write", "create", "unlink", "action_confirm", "button_cancel", "copy", "read_group"])
def test_write_methods_are_impossible(method):
    client, fake = client_for()
    client.connect()
    with pytest.raises(ReadOnlyViolation):
        client.call("purchase.order", method, vals={})
    assert all(m in READ_ONLY_METHODS for _, m in fake.calls)


# ---------------------------------------------------------------- discovery
@pytest.mark.parametrize("version", [(17, 0), (19, 0)])
def test_discovery_finds_real_structure(version):
    client, fake = client_for(version)
    client.connect()
    rep = discover(client, TEAM)
    c, a = rep["candidates"], rep["analysis"]

    assert [f["name"] for f in c["po_buyer_fields"]] == ["activity_user_id", "buyer_ids", "user_id"]  # create_uid excluded
    assert [f["name"] for f in c["po_custom_buyer_like_fields"]] == ["x_studio_user_id"]
    assert c["po_technical_user_fields"] == ["create_uid"]
    assert c["line_order_fields"] == ["order_id"]
    assert c["line_product_fields"] == ["product_id"]
    assert c["line_uom_fields"] == ["product_uom"]
    assert [f["name"] for f in c["line_price_fields"]] == ["price_unit"]
    assert c["barcode_fields"] == {"product.product": ["barcode"], "product.template": ["barcode"],
                                   "product.packaging": ["barcode"]}

    assert a["sample_orders"] == 4 and a["sample_lines"] == 4
    assert a["orders_with_same_product_on_several_lines"] == 1
    assert a["of_which_with_different_prices"] == 1
    assert a["uoms__product_uom"] == {"Units": 2, "Carton": 1, "—": 1}
    assert a["display_types__display_type"] == {"False": 3, "line_section": 1}
    assert a["currencies__currency_id"] == {"SAR": 4}

    buyers = {b["user_id"]: b["orders"] for b in a["buyers_by_field"]["user_id"]}
    assert buyers == {7: 1, 8: 1, 9: 1}
    m2m = {b["user_id"]: (b["name"], b["orders"]) for b in a["buyers_by_field"]["buyer_ids"]}
    assert m2m == {10: ("عبدالله الوراقى", 2), 8: ("حسين شوقى", 1)}
    assert a["orders_with_several_buyers__buyer_ids"] == 1
    assert "activity_user_id" not in a["buyers_by_field"]                        # computed, skipped
    assert a["custom_field__x_studio_user_id"]["filled_orders"] == 1

    # non-stored template barcode skipped; duplicate barcode on variants found
    assert a["barcodes"]["product.product.barcode"] == {
        "records": 4, "with_barcode": 3, "duplicate_barcodes": 1, "duplicate_examples": ["6282"]}
    assert "product.template.barcode" not in a["barcodes"]

    # Arabic spelling variant (ى vs ي) is an exact match after normalisation; English name is only a suggestion
    assert rep["team_matching"]["حسين شوقي"]["exact"][0]["user_id"] == 8
    assert rep["team_matching"]["حسين شوقي"]["exact"][0]["seen_as_buyer_in"] == ["buyer_ids", "user_id"]
    assert rep["team_matching"]["عبدالله الوراقي"]["exact"][0]["seen_as_buyer_in"] == ["buyer_ids"]
    assert rep["team_matching"]["اسامة جندي"]["exact"] == []
    assert any("بدون تطابق تام" in w for w in rep["warnings"])

    assert all(m in READ_ONLY_METHODS for _, m in fake.calls)

    # transfers showroom ↔ Noon (for stagnation): places, operation type, counts and dates — from the real fields
    t = rep["transfers"]
    assert {l["id"] for l in t["locations"]} == {20, 30}
    assert t["picking_types"][0]["name"] == "تحويل لنون" and t["picking_date_field"] == "date_done"
    to_noon = next(p for p in t["pairs"] if p["from_id"] == 20 and p["to_id"] == 30)
    assert (to_noon["transfers"], to_noon["done"]) == (3, 2) and to_noon["last"] == "2026-11-20 10:00:00"
    back = next(p for p in t["pairs"] if p["from_id"] == 30 and p["to_id"] == 20)
    assert back["done"] == 1
    assert t["move_qty_fields"] == ["product_uom_qty", "quantity"]
    assert t["sample_products_barcode"] == {"with_barcode": 1, "without_barcode": 1}

    md = render_summary(rep)
    assert "صالة العرض → NOON/نون شوب استور" in md or "SR/صالة العرض → NOON/نون شوب استور" in md
    body = "\n".join(l for l in md.splitlines() if "التاريخ" not in l)   # the run's time can contain "9.5"
    assert "price_unit" in md and "9.5" not in body and "60.0" not in body   # no prices in the public summary


def test_normalize_name():
    assert normalize_name("أسامة  جندى") == normalize_name("اسامه جندي")
