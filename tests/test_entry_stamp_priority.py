import datetime as dt

import pytest

from app.models import Direction, Letter, ReviewStatus


@pytest.mark.django_db
def test_incoming_received_at_is_empty_until_stamp_confirmation():
    letter = Letter.objects.create(direction=Direction.INCOMING, scanned_at=dt.datetime(2026, 7, 30, tzinfo=dt.UTC))
    assert letter.received_at is None
    assert letter.review_status == ReviewStatus.NEEDS_REVIEW

@pytest.mark.django_db
def test_two_pages_still_belong_to_one_letter():
    from app.models import Document, DocumentPage, LetterDocument
    letter = Letter.objects.create(direction=Direction.INCOMING)
    document = Document.objects.create(direction=Direction.INCOMING, original_filename="prüf brief.pdf", source_path="/data/scan-in/prüf brief.pdf", sha256="a" * 64, file_size=123, page_count=2)
    LetterDocument.objects.create(letter=letter, document=document)
    DocumentPage.objects.create(document=document, page_number=1)
    DocumentPage.objects.create(document=document, page_number=2)
    assert Letter.objects.count() == 1
    assert document.pages.count() == 2
