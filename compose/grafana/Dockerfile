# Grafana's image pin, its datasources, its entrypoint, which sets the admin password before
# Grafana listens, and its health check.
# See docs/gateway.md
FROM grafana/grafana:13.4.0

COPY provisioning /etc/grafana/provisioning

ENTRYPOINT ["sh", "-c", "grafana cli admin reset-admin-password --password-from-stdin </run/secrets/grafana-admin-password && exec /run.sh"]

HEALTHCHECK --start-period=30s --start-interval=1s --interval=5s --timeout=3s --retries=5 \
    CMD ["wget", "--no-verbose", "--tries=1", "--spider", "http://localhost:3000/api/health"]
