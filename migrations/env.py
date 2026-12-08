import logging
from logging.config import fileConfig

from flask import current_app

from alembic import context
from sqlalchemy import inspect, text

# this is the Alembic Config object, which provides
# access to the values within the .ini file in use.
config = context.config

# Interpret the config file for Python logging.
# This line sets up loggers basically.
fileConfig(config.config_file_name)
logger = logging.getLogger('alembic.env')


def get_engine():
    try:
        # this works with Flask-SQLAlchemy<3 and Alchemical
        return current_app.extensions['migrate'].db.get_engine()
    except (TypeError, AttributeError):
        # this works with Flask-SQLAlchemy>=3
        return current_app.extensions['migrate'].db.engine


def get_engine_url():
    try:
        return get_engine().url.render_as_string(hide_password=False).replace(
            '%', '%%')
    except AttributeError:
        return str(get_engine().url).replace('%', '%%')


# add your model's MetaData object here
# for 'autogenerate' support
# from myapp import mymodel
# target_metadata = mymodel.Base.metadata
config.set_main_option('sqlalchemy.url', get_engine_url())
target_db = current_app.extensions['migrate'].db

# other values from the config, defined by the needs of env.py,
# can be acquired:
# my_important_option = config.get_main_option("my_important_option")
# ... etc.


def get_metadata():
    if hasattr(target_db, 'metadatas'):
        return target_db.metadatas[None]
    return target_db.metadata


def run_migrations_offline():
    """Run migrations in 'offline' mode.

    This configures the context with just a URL
    and not an Engine, though an Engine is acceptable
    here as well.  By skipping the Engine creation
    we don't even need a DBAPI to be available.

    Calls to context.execute() here emit the given string to the
    script output.

    """
    url = config.get_main_option("sqlalchemy.url")
    context.configure(
        url=url, target_metadata=get_metadata(), literal_binds=True
    )

    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online():
    """Run migrations in 'online' mode.

    In this scenario we need to create an Engine
    and associate a connection with the context.

    """

    # this callback is used to prevent an auto-migration from being generated
    # when there are no changes to the schema
    # reference: http://alembic.zzzcomputing.com/en/latest/cookbook.html
    def process_revision_directives(context, revision, directives):
        if getattr(config.cmd_opts, 'autogenerate', False):
            script = directives[0]
            if script.upgrade_ops.is_empty():
                directives[:] = []
                logger.info('No changes in schema detected.')

    conf_args = current_app.extensions['migrate'].configure_args
    if conf_args.get("process_revision_directives") is None:
        conf_args["process_revision_directives"] = process_revision_directives

    connectable = get_engine()

    with connectable.connect() as connection:
        # A previous deployment can leave an ancestor revision alongside a
        # merge revision in alembic_version. Alembic treats that as an
        # overlapping requested revision and refuses to traverse the graph.
        # Repair only the known redundant ancestor when the final merge marker
        # is already present. This does not alter application data or schema.
        if inspect(connection).has_table("alembic_version"):
            version_rows = connection.execute(
                text("SELECT version_num FROM alembic_version")
            ).scalars().all()
            if (
                "oma20261006_final" in version_rows
                and "oma20261005_chat_fix" in version_rows
            ):
                logger.warning(
                    "Repairing stale Alembic version marker: "
                    "oma20261005_chat_fix (oma20261006_final is already present)."
                )
                connection.execute(
                    text(
                        "DELETE FROM alembic_version "
                        "WHERE version_num = :stale "
                        "AND :final IN "
                        "(SELECT version_num FROM alembic_version)"
                    ),
                    {
                        "stale": "oma20261005_chat_fix",
                        "final": "oma20261006_final",
                    },
                )
                # This repair happens before Alembic configures its migration
                # transaction. Commit it explicitly so Alembic does not see the
                # redundant ancestor again when it reads alembic_version.
                connection.commit()

        # The inspection SELECT above autobegins a SQLAlchemy transaction.
        # When no stale-marker repair was needed, commit that read transaction
        # before Alembic starts its own migration transaction; otherwise the
        # outer connection close can roll back the revision stamp.
        if connection.in_transaction():
            connection.commit()

        context.configure(
            connection=connection,
            target_metadata=get_metadata(),
            **conf_args
        )

        with context.begin_transaction():
            context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
