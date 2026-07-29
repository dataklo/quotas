from django.conf import settings
from django.db import models


class Direction(models.TextChoices):
    INCOMING = "INCOMING", "Eingang"
    OUTGOING = "OUTGOING", "Ausgang"

class ReviewStatus(models.TextChoices):
    OK = "OK", "Geprüft"
    NEEDS_REVIEW = "NEEDS_REVIEW", "Prüfung erforderlich"

class Document(models.Model):
    direction = models.CharField(max_length=10, choices=Direction.choices)
    original_filename = models.CharField(max_length=255)
    source_path = models.TextField()
    archive_path = models.TextField(blank=True)
    sha256 = models.CharField(max_length=64, unique=True, db_index=True)
    page_count = models.PositiveIntegerField(default=0)
    file_size = models.PositiveBigIntegerField()
    file_created_at = models.DateTimeField(null=True, blank=True)
    file_modified_at = models.DateTimeField(null=True, blank=True)
    imported_at = models.DateTimeField(auto_now_add=True)
    processing_status = models.CharField(max_length=32, default="DISCOVERED")
    processing_error = models.TextField(blank=True)
    raw_ocr_text = models.TextField(blank=True)

class DocumentPage(models.Model):
    document = models.ForeignKey(Document, on_delete=models.CASCADE, related_name="pages")
    page_number = models.PositiveIntegerField()
    rendered_image_path = models.TextField(blank=True)
    width = models.PositiveIntegerField(default=0)
    height = models.PositiveIntegerField(default=0)
    rotation = models.FloatField(default=0)
    raw_ocr_text = models.TextField(blank=True)
    class Meta:
        constraints = [models.UniqueConstraint(fields=["document", "page_number"], name="unique_document_page")]

class Letter(models.Model):
    direction = models.CharField(max_length=10, choices=Direction.choices)
    quotas_letter_number = models.CharField(max_length=32, blank=True, db_index=True)
    quotas_batch = models.CharField(max_length=32, blank=True)
    quotas_type = models.CharField(max_length=32, blank=True)
    quotas_test_value = models.CharField(max_length=64, blank=True)
    sender_name = models.CharField(max_length=255, blank=True)
    sender_address = models.TextField(blank=True)
    recipient_name = models.CharField(max_length=255, blank=True)
    recipient_address = models.TextField(blank=True)
    planned_shipping_date = models.DateField(null=True, blank=True)
    received_at = models.DateField(null=True, blank=True, help_text="Nur Eingangsstempel oder manuelle Bestätigung")
    scanned_at = models.DateTimeField(null=True, blank=True)
    current_status = models.CharField(max_length=32, default="PREPARED")
    review_status = models.CharField(max_length=32, choices=ReviewStatus.choices, default=ReviewStatus.NEEDS_REVIEW)
    confidence = models.FloatField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

class LetterDocument(models.Model):
    letter = models.ForeignKey(Letter, on_delete=models.CASCADE, related_name="letter_documents")
    document = models.OneToOneField(Document, on_delete=models.PROTECT)
    role = models.CharField(max_length=32, default="PRIMARY")

class DetectedCode(models.Model):
    document_page = models.ForeignKey(DocumentPage, on_delete=models.CASCADE, related_name="codes")
    symbology = models.CharField(max_length=32)
    code_type = models.CharField(max_length=32)
    raw_text = models.TextField(blank=True)
    raw_bytes = models.BinaryField(blank=True)
    bounding_box = models.JSONField(default=dict)
    crop_path = models.TextField(blank=True)
    detected_at = models.DateTimeField(auto_now_add=True)

class PostalTrackingIdentifier(models.Model):
    letter = models.OneToOneField(Letter, on_delete=models.CASCADE, related_name="tracking_identifier")
    matrix_raw = models.TextField(blank=True)
    tracking_number = models.CharField(max_length=128, blank=True)
    source = models.CharField(max_length=32, blank=True)
    verified = models.BooleanField(default=False)
    verified_at = models.DateTimeField(null=True, blank=True)

class TrackingEvent(models.Model):
    letter = models.ForeignKey(Letter, on_delete=models.CASCADE, related_name="tracking_events")
    tracking_number = models.CharField(max_length=128)
    raw_status = models.CharField(max_length=255, blank=True)
    raw_description = models.TextField(blank=True)
    raw_location = models.CharField(max_length=255, blank=True)
    event_timestamp = models.DateTimeField()
    normalized_status = models.CharField(max_length=32, default="TRACKING_UNKNOWN")
    service = models.CharField(max_length=32, blank=True)
    raw_response_json = models.JSONField(null=True, blank=True)
    deduplication_key = models.CharField(max_length=64, unique=True)
    first_seen_at = models.DateTimeField(auto_now_add=True)
    last_seen_at = models.DateTimeField(auto_now=True)

class EntryStampCandidate(models.Model):
    letter = models.ForeignKey(Letter, on_delete=models.CASCADE, related_name="entry_stamp_candidates")
    document_page = models.ForeignKey(DocumentPage, on_delete=models.CASCADE)
    raw_text = models.TextField()
    parsed_date = models.DateField(null=True, blank=True)
    bounding_box = models.JSONField(default=dict)
    rotation = models.FloatField(default=0)
    confidence = models.FloatField(default=0)
    crop_path = models.TextField(blank=True)
    selected = models.BooleanField(default=False)
    rejection_reason = models.TextField(blank=True)

class QuotasBatch(models.Model):
    batch_number = models.CharField(max_length=64, unique=True)
    participant_number = models.CharField(max_length=64, blank=True)
    shipping_period = models.CharField(max_length=128, blank=True)

class QuotasShipmentItem(models.Model):
    batch = models.ForeignKey(QuotasBatch, on_delete=models.PROTECT, related_name="items")
    letter_number = models.CharField(max_length=32)
    planned_shipping_date = models.DateField(null=True, blank=True)
    recipient_raw = models.TextField(blank=True)
    matched_letter = models.OneToOneField(Letter, null=True, blank=True, on_delete=models.SET_NULL)
    matching_score = models.FloatField(null=True, blank=True)

class TimelineEvent(models.Model):
    letter = models.ForeignKey(Letter, on_delete=models.CASCADE, related_name="timeline")
    timestamp = models.DateTimeField()
    event_type = models.CharField(max_length=40)
    title = models.CharField(max_length=255)
    description = models.TextField(blank=True)
    source = models.CharField(max_length=64)
    source_document = models.ForeignKey(Document, null=True, blank=True, on_delete=models.SET_NULL)
    source_page = models.PositiveIntegerField(null=True, blank=True)
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL)
    metadata_json = models.JSONField(default=dict)

class AuditLog(models.Model):
    letter = models.ForeignKey(Letter, on_delete=models.CASCADE, related_name="audit_logs")
    field_name = models.CharField(max_length=128)
    old_value = models.TextField(blank=True)
    new_value = models.TextField(blank=True)
    reason = models.TextField()
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT)
    created_at = models.DateTimeField(auto_now_add=True)

class ImportJob(models.Model):
    source = models.CharField(max_length=255)
    status = models.CharField(max_length=32, default="PENDING")
    error = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
