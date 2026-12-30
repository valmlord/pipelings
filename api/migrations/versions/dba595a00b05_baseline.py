"""baseline

Revision ID: dba595a00b05
Revises:
Create Date: 2026-12-30 02:42:36.107142

"""

from collections.abc import Sequence

# revision identifiers, used by Alembic.
revision: str = "dba595a00b05"
down_revision: str | Sequence[str] | None = None
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""


def downgrade() -> None:
    """Downgrade schema."""
