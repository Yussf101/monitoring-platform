FROM python:3.12.16-slim-trixie

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    HOME=/home/ansible

# Install Ansible + SSH client
RUN pip install --no-cache-dir ansible requests && \
    apt-get update && apt-get install -y --no-install-recommends \
        openssh-client sshpass && \
    rm -rf /var/lib/apt/lists/* && \
    groupadd -g 10001 ansible && \
    useradd -u 10001 -g 10001 -m -d /home/ansible -s /bin/sh ansible

WORKDIR /ansible

# Copy the entire Ansible project
COPY --chown=10001:10001 . .

# Make inventory script executable and preserve non-root ownership
RUN chmod +x inventory/dynamic_inventory.py /ansible/entrypoint.sh && \
    cp /ansible/entrypoint.sh /entrypoint.sh && \
    chown 10001:10001 /entrypoint.sh && \
    chmod +x /entrypoint.sh

USER 10001:10001

# Default command: run the site playbook
ENTRYPOINT ["/entrypoint.sh"]
CMD ["site.yml"]
