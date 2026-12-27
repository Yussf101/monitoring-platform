"""nullable_alert_target_id_and_source_label

Revision ID: 9c2e7a41b8d0
Revises: 45e7c21939f9
Create Date: 2026-12-26 22:15:00.000000
"""
from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = '9c2e7a41b8d0'
down_revision: Union[str, None] = '45e7c21939f9'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.alter_column(
        'alerts',
        'target_id',
        existing_type=sa.Integer(),
        nullable=True,
    )
    op.add_column(
        'alerts',
        sa.Column('source_label', sa.String(length=255), nullable=True),
    )


def downgrade() -> None:
    op.drop_column('alerts', 'source_label')
    op.execute("DELETE FROM alerts WHERE target_id IS NULL")
    op.alter_column(
        'alerts',
        'target_id',
        existing_type=sa.Integer(),
        nullable=False,
    )
