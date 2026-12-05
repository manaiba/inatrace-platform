"""A traceability journey through the mock scenario.

The journey is read-only: it signs in as the mock company administrator and checks
the farmer, purchase, payment, processing and public label that
``fixtures/mockup/`` creates. It is opt-in; see ``--journey-url`` and
``--seed-journey`` in ``conftest.py``.
"""
from __future__ import annotations

import re

from playwright.sync_api import expect

MOCK_FARMER = "Ana Produtora"
MOCK_PLOT = "Mock Ana north plot"
MOCK_PURCHASE = "MOCK-PO-2026-001"
MOCK_PAYMENT_AMOUNT = "6,000 BRL"
MOCK_PROCESSING_ACTION = "Mock drying"
MOCK_PRODUCT = "Café Serra Azul Mock"
MOCK_LABEL_TITLE = "Café Serra Azul — Lote de demonstração"
MOCK_LABEL = "mockcafeserraazul2026"


def visible(page, text, timeout: int = 30_000):
    """Wait for a visible element containing text (case-insensitive substring)."""
    locator = page.get_by_text(text, exact=False).first
    expect(locator).to_be_visible(timeout=timeout)
    return locator


def login(page, base_url: str, credentials: dict) -> None:
    page.goto(f"{base_url}/en/login")
    page.get_by_placeholder("Enter your username").wait_for(timeout=60_000)

    cookies = page.get_by_role("button", name="OK")
    if cookies.count():
        cookies.click()

    page.get_by_placeholder("Enter your username").fill(credentials["email"])
    page.get_by_placeholder("Enter your password").fill(credentials["password"])
    page.get_by_role("button", name="Login").click()
    page.wait_for_url(lambda url: "/login" not in url, timeout=30_000)

    # A user with more than one company gets the selector after login.
    selector = page.get_by_text("Select company", exact=False)
    if selector.count():
        company = page.get_by_text("Mock INATrace Café", exact=False).first
        if company.count():
            company.click()
        page.get_by_role("button", name="Confirm").click()
        page.wait_for_load_state("networkidle")

    # Wait for the selected company before leaving the home page: navigating away
    # while its profile requests are still in flight leaves the next list empty.
    page.get_by_text("Mock INATrace Café", exact=False).first.wait_for(timeout=30_000)
    page.wait_for_load_state("networkidle")

    # The onboarding modal can appear on the first login of a new user.
    later = page.get_by_text("Maybe later", exact=False)
    if later.count():
        later.click()


def test_traceability_journey(journey_page, journey_stack, mock_scenario, browser, detail):
    """A company user follows the mock chain from farmer to public label."""
    base_url = journey_stack.base_url
    page = journey_page
    login(page, base_url, mock_scenario)
    detail("login")

    page.goto(f"{base_url}/en/my-farmers")
    visible(page, "Farmers")
    farmer = page.get_by_role("row", name=re.compile(r"Ana\s+Produtora"))
    expect(farmer).to_be_visible(timeout=30_000)
    farmer.get_by_text("Edit", exact=True).click()
    visible(page, "Plots")
    # The form does not materialize the mock plot control in this frontend build;
    # the persisted plot is checked through the API while the Plots section is open.
    match = re.search(r"/my-farmers/edit/(\d+)", page.url)
    assert match, f"unexpected farmer edit URL: {page.url}"
    farmer_response = mock_scenario["session"].get(
        f"{base_url}/api/company/userCustomers/{match.group(1)}", timeout=30)
    assert farmer_response.status_code == 200, farmer_response.text
    plots = farmer_response.json().get("data", {}).get("plots") or []
    assert any(plot.get("plotName") == MOCK_PLOT for plot in plots), plots
    detail("farmer and plot")

    page.goto(f"{base_url}/en/my-stock/deliveries/tab")
    visible(page, "Deliveries")
    visible(page, "Mock specialty green coffee")
    visible(page, MOCK_FARMER)
    visible(page, "1,200")
    detail("purchase")

    page.goto(f"{base_url}/en/my-stock/payments/tab")
    visible(page, "Payments")
    visible(page, MOCK_FARMER)
    visible(page, MOCK_PAYMENT_AMOUNT)
    detail("payment")

    page.goto(f"{base_url}/en/my-stock/processing/tab")
    visible(page, "Processing")
    visible(page, MOCK_PROCESSING_ACTION)
    detail("processing")

    page.goto(f"{base_url}/en/product-labels")
    product = page.get_by_role("link", name=MOCK_PRODUCT)
    expect(product).to_be_visible(timeout=30_000)
    href = product.get_attribute("href") or ""
    match = re.search(r"/product-labels/(\d+)/product", href)
    assert match, f"unexpected product link: {href}"
    page.goto(f"{base_url}/en/product-labels/{match.group(1)}")
    visible(page, MOCK_LABEL_TITLE)
    detail("label")

    # The public page must work in a fresh, unauthenticated context.
    context = journey_stack.browser_context(browser)
    public = context.new_page()
    try:
        public.goto(f"{base_url}/en/p-cd/{MOCK_LABEL}/EMPTY")
        cookies = public.get_by_role("button", name="OK")
        if cookies.count():
            cookies.click()
        visible(public, "PRODUCT JOURNEY")
        public.get_by_role("button", name="PRODUCT JOURNEY").click()
        public.wait_for_url(lambda url: "/journey" in url, timeout=30_000)
        visible(public, "Product journey")
        content = public.content()
        assert MOCK_PURCHASE not in content, "the public page exposed an internal stock-order identifier"
        assert "MOCK-FARMER-001" not in content, "the public page exposed an internal farmer identifier"
    finally:
        context.close()
    draft = journey_stack.http.get(
        f"{base_url}/api/public/product/label/mockcafeserraazuldraft2026", timeout=30)
    assert draft.status_code != 200, "the unpublished label is publicly readable"
    detail("public label")
