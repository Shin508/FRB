FROM python:3.14-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && useradd --system --uid 10001 stefy && mkdir /data && chown stefy /data
COPY source.py service.py store.py mail.py ai_proxy.py ./
USER stefy
ENV STEFY_DB=/data/stefy.sqlite
VOLUME ["/data"]
EXPOSE 8000
CMD ["uvicorn","service:app","--host","0.0.0.0","--port","8000","--workers","1","--no-access-log"]

