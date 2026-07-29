.PHONY: test lint typecheck migrate
test:
	pytest
lint:
	ruff check .
typecheck:
	mypy briefmonitor app
migrate:
	python manage.py makemigrations app
