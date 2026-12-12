"""Optional Gemini relay for the authenticated single-user installation."""
import asyncio
import json
import os
import re
from pathlib import Path
import httpx
from fastapi import APIRouter, HTTPException, Request, Response
from fastapi.responses import StreamingResponse

router = APIRouter(prefix="/v1/ai")
BASE = "https://generativelanguage.googleapis.com/v1beta/"
MAX_BODY = 2 * 1024 * 1024
slots = asyncio.Semaphore(3)


def keys():
    location = os.getenv("GEMINI_KEYS_FILE")
    if not location:
        raise HTTPException(503,"Configurare le credenziali Gemini sul servizio")
    try:
        values = json.loads(Path(location).read_text(encoding="utf-8"))
        if not isinstance(values,list) or not values or len(values)>20 or not all(isinstance(k,str) and k.strip() for k in values):
            raise ValueError()
        return values
    except (OSError,ValueError):
        raise HTTPException(503,"Configurazione Gemini non valida") from None


@router.get("/keys")
def aliases():
    return {"count":len(keys())}


@router.api_route("/{slot}/models",methods=["GET"])
@router.api_route("/{slot}/models/{operation}",methods=["POST"])
async def relay(slot:int,request:Request,operation:str=""):
    configured = keys()
    if not 0 <= slot < len(configured): raise HTTPException(404)
    if operation and not re.fullmatch(r"gemini-[A-Za-z0-9._-]+:(generateContent|streamGenerateContent)",operation):
        raise HTTPException(400)
    if request.method == "POST" and not operation: raise HTTPException(400)
    query = dict(request.query_params)
    if not set(query).issubset({"alt","pageSize","pageToken"}): raise HTTPException(400)
    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > MAX_BODY: raise HTTPException(413)
        body.extend(chunk)
    url = BASE + "models" + ("/"+operation if operation else "")
    if slots.locked(): raise HTTPException(429)
    await slots.acquire()
    client = httpx.AsyncClient(timeout=90,follow_redirects=False)
    try:
        req = client.build_request(request.method,url,params=query,content=bytes(body),
               headers={"x-goog-api-key":configured[slot],"Content-Type":"application/json"})
        upstream = await client.send(req,stream=True)
        if not upstream.is_success:
            raise HTTPException(upstream.status_code if upstream.status_code >= 400 else 502,"Richiesta Gemini non riuscita")
    except Exception as error:
        await client.aclose()
        slots.release()
        if isinstance(error,HTTPException): raise
        raise HTTPException(502,"Gemini non raggiungibile") from None

    async def stream():
        try:
            async for chunk in upstream.aiter_bytes():
                yield chunk
        finally:
            await upstream.aclose()
            await client.aclose()
            slots.release()
    mime = "text/event-stream" if operation.endswith(":streamGenerateContent") else "application/json"
    return StreamingResponse(stream(),media_type=mime,headers={"Cache-Control":"no-store","X-Accel-Buffering":"no"})

