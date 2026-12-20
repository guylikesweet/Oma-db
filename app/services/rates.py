"""
Monthly shipping rate lookup.

The flat CBM rate changes month to month. This is the single place that
decides which rate applies for a given date, so product estimates and
batch-arrival costing never drift apart.
"""
from decimal import Decimal

from app.models import MonthlyShippingRate, MonthlyAirRate

DEFAULT_RATE_PER_CBM = Decimal("600000.00")  # fallback if no rate has been recorded at all

# Weight charge added on top of the CBM charge: NGN per kg of actual product
# weight. Shipping cost = (CBM x that month's CBM rate) + (kg x per-kg rate).
# The live value is set in Settings; this is only the fallback.
DEFAULT_RATE_PER_KG = Decimal("1115")


def get_rate_per_kg():
    """The per-kg shipping rate currently set in Settings."""
    from app.services.settings import get_settings

    value = get_settings().shipping_rate_per_kg
    return Decimal(str(value)) if value is not None else DEFAULT_RATE_PER_KG


def get_rate_for_month(target_date):
    """
    Returns the rate_per_cbm in effect for target_date's month.
    Matches by YEAR + MONTH only — not by exact date — so it doesn't matter
    which day of the month a rate row was saved with (the admin form doesn't
    force the 1st; someone editing a rate "today" would naturally pick today's
    date, and this must still be recognized as that month's rate).
    Falls back to the most recent earlier month's rate if the target month
    isn't recorded, and finally to DEFAULT_RATE_PER_CBM if nothing exists yet.
    """
    month_start = target_date.replace(day=1)
    if month_start.month == 12:
        next_month_start = month_start.replace(year=month_start.year + 1, month=1)
    else:
        next_month_start = month_start.replace(month=month_start.month + 1)

    exact = (
        MonthlyShippingRate.query.filter(
            MonthlyShippingRate.month >= month_start,
            MonthlyShippingRate.month < next_month_start,
        )
        .order_by(MonthlyShippingRate.month.desc())
        .first()
    )
    if exact:
        return exact.rate_per_cbm

    most_recent_prior = (
        MonthlyShippingRate.query.filter(MonthlyShippingRate.month < month_start)
        .order_by(MonthlyShippingRate.month.desc())
        .first()
    )
    if most_recent_prior:
        return most_recent_prior.rate_per_cbm

    return DEFAULT_RATE_PER_CBM


class RateMissingError(ValueError):
    """A rate needed for a calculation hasn't been set yet."""


def get_air_rate_for_month(target_date, rate_type='normal'):
    """
    The monthly AIR rate (NGN per volumetric kg) in effect for target_date's
    month, matched by year + month like the sea rate. Falls back to the most
    recent earlier month. Unlike the sea rate there is NO built-in default:
    returns None if no air rate has ever been recorded, so callers can leave
    an air figure out (estimates) or refuse to go ahead (batch arrival)
    rather than quietly charge zero.
    """
    rate_type = str(rate_type or 'normal').strip().lower()
    if rate_type not in ('normal', 'express'):
        raise ValueError('Air rate type must be normal or express.')
    month_start = target_date.replace(day=1)
    if month_start.month == 12:
        next_month_start = month_start.replace(year=month_start.year + 1, month=1)
    else:
        next_month_start = month_start.replace(month=month_start.month + 1)

    exact = (
        MonthlyAirRate.query.filter(
            MonthlyAirRate.rate_type == rate_type,
            MonthlyAirRate.month >= month_start,
            MonthlyAirRate.month < next_month_start,
        )
        .order_by(MonthlyAirRate.month.desc())
        .first()
    )
    if exact:
        return exact.rate_per_kg

    prior = (
        MonthlyAirRate.query.filter(MonthlyAirRate.rate_type == rate_type, MonthlyAirRate.month < month_start)
        .order_by(MonthlyAirRate.month.desc())
        .first()
    )
    return prior.rate_per_kg if prior else None


def require_air_rate_for_month(target_date, rate_type='normal'):
    rate = get_air_rate_for_month(target_date, rate_type=rate_type)
    if rate is None:
        raise RateMissingError(
            "No Air rate has been set yet. Add it under Rates > Monthly > Air > Normal or Express first."
        )
    return rate


def get_volume_rate(mode, target_date):
    """The rate for the VOLUME part of shipping for a batch's mode: the sea
    rate (per CBM) or the air rate (per volumetric kg). Air must be set."""
    from app.models import ShipmentBatch

    if mode in ShipmentBatch.AIR_MODES:
        rate_type = "express" if mode == ShipmentBatch.MODE_AIR_EXPRESS else "normal"
        return require_air_rate_for_month(target_date, rate_type=rate_type)
    return get_rate_for_month(target_date)
