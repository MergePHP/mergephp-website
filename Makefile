.PHONY: build install generate build-site serve watch test lint fix-lint coverage bash help

# All targets go through docker-compose.yml, so local dev and CI share one
# definition of the image, mounts, and ports.
COMPOSE = docker compose
RUN = $(COMPOSE) run --rm app
HOST_PORT = 8000
ARGS ?=

# Default target
help:
	@echo "Available commands:"
	@echo "  make build       - Build the Docker image"
	@echo "  make install     - Install Composer dependencies"
	@echo "  make generate    - Generate a new meetup"
	@echo "  make build-site  - Build the static site"
	@echo "                     Example: make build-site ARGS='-- -vvv'"
	@echo "  make serve       - Serve the site on localhost:$(HOST_PORT)"
	@echo "  make watch       - Watch changes, build, and serve the site on localhost:$(HOST_PORT)"
	@echo "                     Example: make watch ARGS='-vvv'"
	@echo "  make test        - Run PHPUnit tests"
	@echo "  make lint        - Check code style"
	@echo "  make fix-lint    - Fix lint errors automatically"
	@echo "  make coverage    - Generate code coverage report"
	@echo "  make bash        - Open a bash shell in the container"

# Build the Docker image
build:
	$(COMPOSE) build

# Install dependencies
install: build
	$(RUN) composer install

# Generate a new meetup
generate: build
	$(RUN) composer generate

# Build the static site
build-site: build
	$(RUN) composer build $(ARGS)

# Serve the site
serve: build
	$(COMPOSE) run --rm --service-ports app

# Watch changes, build, and serve the site
watch: build
	$(COMPOSE) run --rm --service-ports app php console.php watch --host=0.0.0.0 $(ARGS)

# Run tests
test: build
	$(RUN) composer test

# Run lint check
lint: build
	$(RUN) composer lint

# Fix lint errors
fix-lint: build
	$(RUN) composer fix-lint-errors

# Generate code coverage
coverage: build
	$(RUN) composer coverage

# Open a bash shell in the container
bash: build
	$(RUN) bash
