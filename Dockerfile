FROM python:3.14-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_ROOT_USER_ACTION=ignore

# Install the app and its runtime dependencies only. requirements.txt is used
# as a constraints file: it fixes gunicorn's version but installs nothing by itself,
# so test and lint tools (pytest, ruff) never enter the image.
WORKDIR /build
COPY pyproject.toml README.md LICENSE requirements.txt ./
COPY carbon_cost ./carbon_cost
RUN pip install --constraint requirements.txt . gunicorn \
    && rm -rf /build

# Run as an unprivileged user. /data holds the database, supplied at run time.
RUN useradd --system --user-group --uid 10001 --no-create-home --shell /usr/sbin/nologin app \
    && mkdir /data \
    && chown app:app /data

USER 10001:10001
WORKDIR /data
EXPOSE 8000

CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "1", "--threads", "4", "--no-control-socket", "carbon_cost.app:create_app('/data/carbon_cost.db')"]
