# The mock backend scripts/gateway-mocks.sh runs as every row and as Azure.
# See docs/gateway.md
FROM python:3.15.3-alpine
COPY mock.py /mock.py
USER 65534
ENTRYPOINT ["python3", "/mock.py"]
