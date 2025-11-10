FROM python:3.12-slim

# Prevent Python from buffering stdout and stderr.
ENV PYTHONUNBUFFERED=1

# Create the secure user and group.
RUN addgroup --system --gid 1001 secops && \
    adduser --system --uid 1001 --ingroup secops controller

WORKDIR /app

# Ensure the non-root user owns the working directory.
RUN chown 1001:1001 /app

# Copy requirements and install as root.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY --chown=1001:1001 main.py .

# Switch to non-root user.
USER 1001

CMD ["python", "main.py"]
