
from app.sections import split_sections, HeadingReader

def test_a_new_reader_starts_with_nothing_read():
    reader = HeadingReader()

    assert reader.sections == [];
    assert reader.is_heading is False

def test_splits_a_document_by_its_headings():
    html = "<h2>Brief</h2><p>Read this</p><h2>Rules</h2><p>No late work</p>"

    assert split_sections(html) == [
       {"heading": "Brief", "text": "Read this"},
       {"heading": "Rules", "text": "No late work"},
    ]