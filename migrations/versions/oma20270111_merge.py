"""Merge the shared-space approval and customer-account migration branches.

Revision ID: oma20270111_merge
Revises: oma20261230_sharedspace_approval, oma20270110_customer_accounts
"""
revision = "oma20270111_merge"
down_revision = ("oma20261230_sharedspace_approval", "oma20270110_customer_accounts")
branch_labels = None
depends_on = None


def upgrade():
    # Both parent branches contain their own schema changes. This revision
    # records their convergence without changing application tables.
    pass


def downgrade():
    # A merge revision has no schema operations to reverse.
    pass
