from sqlalchemy import create_engine, MetaData, Table, Column, Integer, String

from scripts.staging_schema_smoke import schema_drift, validate_database


def test_staging_schema_smoke_passes_for_complete_schema():
    engine = create_engine("sqlite:///:memory:")
    metadata = MetaData()
    Table("users", metadata, Column("id", Integer, primary_key=True), Column("username", String))
    Table("sales", metadata, Column("id", Integer, primary_key=True))
    metadata.create_all(engine)

    report = validate_database(engine, metadata)

    assert report["missing_tables"] == []
    assert report["missing_columns"] == {}
    assert report["migration_error"] is None


def test_staging_schema_smoke_reports_missing_tables_and_columns():
    engine = create_engine("sqlite:///:memory:")
    expected = MetaData()
    Table("users", expected, Column("id", Integer, primary_key=True), Column("username", String))
    Table("sales", expected, Column("id", Integer, primary_key=True), Column("total_amount", Integer))
    actual = MetaData()
    Table("users", actual, Column("id", Integer, primary_key=True))
    actual.create_all(engine)

    report = schema_drift(engine, expected)

    assert report["missing_tables"] == ["sales"]
    assert report["missing_columns"] == {"users": ["username"]}
