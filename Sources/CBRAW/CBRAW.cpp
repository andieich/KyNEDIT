#include "CBRAW.h"
#include "BlackmagicRawAPI.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {

struct DecodeCtx {
    std::mutex m;
    std::condition_variable cv;
    bool done = false;
    HRESULT result = E_FAIL;
    uint8_t* out = nullptr;
    uint32_t capacity = 0;
    uint32_t width = 0, height = 0;
    BlackmagicRawResolutionScale scale = blackmagicRawResolutionScaleFull;
    // Si renseigné : le job ne décode pas l'image, il lit juste des métadonnées PAR IMAGE (ex. « iso »,
    // « shutter_value », « aperture » - voir braw_frame_camera_settings) sur l'IBlackmagicRawFrame obtenu
    // par la lecture - ces clés-là n'existent que là, pas sur IBlackmagicRawClip::GetMetadata (qui, lui,
    // ne voit que les métadonnées par CLIP comme "camera_type" ou "reel_name"). Toutes lues en un seul job
    // (une seule lecture d'image) plutôt qu'un job par clé.
    bool metadataOnly = false;
    std::vector<std::string> metaKeys;
    std::vector<std::string> metaValues;   // même index que metaKeys ; vide si la clé est absente

    void finish(HRESULT r) {
        std::lock_guard<std::mutex> g(m);
        result = r; done = true;
        cv.notify_all();
    }
};

bool sameIID(REFIID a, REFIID b) { return memcmp(&a, &b, sizeof(CFUUIDBytes)) == 0; }

std::string cfToUTF8(CFStringRef s) {
    if (!s) return {};
    char buf[512];
    if (CFStringGetCString(s, buf, sizeof(buf), kCFStringEncodingUTF8)) return buf;
    return {};
}

/// Convertit une Variant du SDK en texte quel que soit son type réel, sans unité ajoutée - celle-ci, quand
/// la clé en a une (ex. « f4.8 », « 180° », « 31mm »), est déjà dans la chaîne écrite par la caméra (type
/// blackmagicRawVariantTypeString). Faux pour un tableau (ex. courbes de distorsion d'objectif) : pas une
/// métadonnée caméra scalaire affichable telle quelle.
bool variantToString(const Variant& v, std::string& out) {
    switch (v.vt) {
        case blackmagicRawVariantTypeU8: out = std::to_string((int)v.iVal); return true;
        case blackmagicRawVariantTypeS16: out = std::to_string(v.iVal); return true;
        case blackmagicRawVariantTypeU16: out = std::to_string(v.uiVal); return true;
        case blackmagicRawVariantTypeS32: out = std::to_string(v.intVal); return true;
        case blackmagicRawVariantTypeU32: out = std::to_string(v.uintVal); return true;
        case blackmagicRawVariantTypeFloat32: out = std::to_string(v.fltVal); return true;
        case blackmagicRawVariantTypeFloat64: out = std::to_string(v.dblVal); return true;
        case blackmagicRawVariantTypeString: out = cfToUTF8(v.bstrVal); return true;
        default: return false;
    }
}

class Callback : public IBlackmagicRawCallback {
public:
    void ReadComplete(IBlackmagicRawJob* job, HRESULT result, IBlackmagicRawFrame* frame) override {
        DecodeCtx* ctx = nullptr;
        job->GetUserData((void**)&ctx);
        if (!ctx) return;
        if (ctx->metadataOnly) {
            ctx->metaValues.assign(ctx->metaKeys.size(), std::string());
            if (SUCCEEDED(result)) {
                for (size_t i = 0; i < ctx->metaKeys.size(); i++) {
                    CFStringRef cfKey = CFStringCreateWithCString(kCFAllocatorDefault, ctx->metaKeys[i].c_str(), kCFStringEncodingUTF8);
                    Variant v; VariantInit(&v);
                    std::string text;
                    if (SUCCEEDED(frame->GetMetadata(cfKey, &v)) && variantToString(v, text)) ctx->metaValues[i] = text;
                    VariantClear(&v);
                    CFRelease(cfKey);
                }
            }
            ctx->finish(result);
            return;
        }
        IBlackmagicRawJob* decode = nullptr;
        if (SUCCEEDED(result)) result = frame->SetResourceFormat(blackmagicRawResourceFormatBGRAU8);
        if (SUCCEEDED(result)) result = frame->SetResolutionScale(ctx->scale);
        if (SUCCEEDED(result)) result = frame->CreateJobDecodeAndProcessFrame(nullptr, nullptr, &decode);
        if (SUCCEEDED(result)) { decode->SetUserData(ctx); result = decode->Submit(); }
        if (decode) decode->Release();
        if (FAILED(result)) ctx->finish(result);
    }
    void ProcessComplete(IBlackmagicRawJob* job, HRESULT result, IBlackmagicRawProcessedImage* image) override {
        DecodeCtx* ctx = nullptr;
        job->GetUserData((void**)&ctx);
        if (!ctx) return;
        uint32_t w = 0, h = 0, size = 0; void* data = nullptr;
        if (SUCCEEDED(result)) result = image->GetWidth(&w);
        if (SUCCEEDED(result)) result = image->GetHeight(&h);
        if (SUCCEEDED(result)) result = image->GetResourceSizeBytes(&size);
        if (SUCCEEDED(result)) result = image->GetResource(&data);
        if (SUCCEEDED(result)) {
            if (size > ctx->capacity) result = E_OUTOFMEMORY;
            else { memcpy(ctx->out, data, size); ctx->width = w; ctx->height = h; }
        }
        ctx->finish(result);
    }
    void ReadAudioComplete(IBlackmagicRawJob*, HRESULT, IBlackmagicRawAudioBuffer*) override {}
    void DecodeComplete(IBlackmagicRawJob*, HRESULT) override {}
    void TrimProgress(IBlackmagicRawJob*, float) override {}
    void TrimComplete(IBlackmagicRawJob*, HRESULT) override {}
    void SidecarMetadataParseWarning(IBlackmagicRawClip*, CFStringRef, uint32_t, CFStringRef) override {}
    void SidecarMetadataParseError(IBlackmagicRawClip*, CFStringRef, uint32_t, CFStringRef) override {}
    void PreparePipelineComplete(void*, HRESULT) override {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, LPVOID* out) override {
        if (!out) return E_POINTER;
        if (sameIID(iid, IID_IBlackmagicRawCallback) || sameIID(iid, CFUUIDGetUUIDBytes(IUnknownUUID))) { *out = static_cast<IBlackmagicRawCallback*>(this); AddRef(); return S_OK; }
        *out = nullptr; return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { ULONG n = --refs; if (n == 0) delete this; return n; }
private:
    std::atomic<ULONG> refs{1};
};

}  // namespace

struct BRAWClip {
    IBlackmagicRawFactory* factory = nullptr;
    IBlackmagicRaw* codec = nullptr;
    IBlackmagicRawClip* clip = nullptr;
    IBlackmagicRawClipAudio* audio = nullptr;
    Callback* callback = nullptr;
    std::mutex lock;   // un décodage à la fois par clip (le SDK parallélise lui-même)
};

BRAWClip* braw_open(const char* path, const char* frameworkDirs) {
    IBlackmagicRawFactory* factory = nullptr;
    std::string dirs = frameworkDirs ? frameworkDirs : "";
    size_t pos = 0;
    while (!factory && pos <= dirs.size()) {
        size_t next = dirs.find(':', pos);
        std::string dir = dirs.substr(pos, next == std::string::npos ? std::string::npos : next - pos);
        if (!dir.empty()) {
            CFStringRef cf = CFStringCreateWithCString(kCFAllocatorDefault, dir.c_str(), kCFStringEncodingUTF8);
            factory = CreateBlackmagicRawFactoryInstanceFromPath(cf);
            CFRelease(cf);
        }
        if (next == std::string::npos) break;
        pos = next + 1;
    }
    if (!factory) return nullptr;
    auto* c = new BRAWClip();
    c->factory = factory;
    CFStringRef file = CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8);
    bool ok = SUCCEEDED(factory->CreateCodec(&c->codec)) && SUCCEEDED(c->codec->OpenClip(file, &c->clip));
    CFRelease(file);
    if (ok) { c->callback = new Callback(); ok = SUCCEEDED(c->codec->SetCallback(c->callback)); }
    if (!ok) { braw_close(c); return nullptr; }
    c->clip->QueryInterface(IID_IBlackmagicRawClipAudio, (void**)&c->audio);   // absent : pas de piste audio
    return c;
}

void braw_close(BRAWClip* c) {
    if (!c) return;
    if (c->codec) c->codec->FlushJobs();
    if (c->audio) c->audio->Release();
    if (c->clip) c->clip->Release();
    if (c->codec) c->codec->Release();
    if (c->callback) c->callback->Release();
    if (c->factory) c->factory->Release();
    delete c;
}

int braw_info(BRAWClip* c, uint32_t* w, uint32_t* h, float* fps, uint64_t* frames) {
    if (!c) return -1;
    if (FAILED(c->clip->GetWidth(w)) || FAILED(c->clip->GetHeight(h)) || FAILED(c->clip->GetFrameRate(fps)) || FAILED(c->clip->GetFrameCount(frames))) return -2;
    return 0;
}

int braw_timecode(BRAWClip* c, uint64_t frame, char* out, uint32_t cap) {
    CFStringRef s = nullptr;
    if (!c || FAILED(c->clip->GetTimecodeForFrame(frame, &s))) return -1;
    std::string t = cfToUTF8(s);
    strncpy(out, t.c_str(), cap - 1); out[cap - 1] = 0;
    return 0;
}

int braw_camera(BRAWClip* c, char* out, uint32_t cap) {
    CFStringRef s = nullptr;
    if (!c || FAILED(c->clip->GetCameraType(&s))) return -1;
    std::string t = cfToUTF8(s);
    strncpy(out, t.c_str(), cap - 1); out[cap - 1] = 0;
    return 0;
}

int braw_metadata_string(BRAWClip* c, const char* key, char* out, uint32_t cap) {
    if (!c || !key) return -1;
    CFStringRef cfKey = CFStringCreateWithCString(kCFAllocatorDefault, key, kCFStringEncodingUTF8);
    Variant v; VariantInit(&v);
    HRESULT r = c->clip->GetMetadata(cfKey, &v);
    CFRelease(cfKey);
    std::string text;
    bool ok = SUCCEEDED(r) && variantToString(v, text) && !text.empty();
    VariantClear(&v);
    if (!ok) return -1;
    strncpy(out, text.c_str(), cap - 1); out[cap - 1] = 0;
    return 0;
}

/// Réglages caméra au sens propre (ISO, obturation, ouverture) : ils vivent sur l'image elle-même, pas sur
/// le clip - voir le sample ExtractMetadata du SDK, dont la section « Frame N Metadata » (clés "iso",
/// "shutter_value", "aperture") est distincte de sa « Clip Metadata » (clés comme "camera_type",
/// "reel_name", lues elles par braw_metadata_string). Lit l'image `frame` (0 suffit : ces réglages ne
/// changent normalement pas pendant un plan) en un seul job de lecture (voir DecodeCtx::metadataOnly),
/// sans décoder l'image - les trois en une seule lecture plutôt qu'une par clé. `out` : au moins 3×`cap`
/// octets, un bloc de `cap` par champ (iso, shutter, aperture dans cet ordre) ; chaîne vide si absente.
int braw_frame_camera_settings(BRAWClip* c, uint64_t frame, char* out, uint32_t cap) {
    if (!c) return -1;
    std::lock_guard<std::mutex> guard(c->lock);
    auto* ctx = new DecodeCtx();
    ctx->metadataOnly = true; ctx->metaKeys = {"iso", "shutter_value", "aperture"};
    IBlackmagicRawJob* job = nullptr;
    HRESULT r = c->clip->CreateJobReadFrame(frame, &job);
    if (SUCCEEDED(r)) { job->SetUserData(ctx); r = job->Submit(); job->Release(); }
    if (FAILED(r)) { delete ctx; return -2; }
    std::unique_lock<std::mutex> lk(ctx->m);
    if (!ctx->cv.wait_for(lk, std::chrono::seconds(60), [&] { return ctx->done; })) return -3;
    HRESULT result = ctx->result;
    std::vector<std::string> values = ctx->metaValues;
    lk.unlock();
    delete ctx;
    if (FAILED(result)) return -4;
    for (size_t i = 0; i < values.size() && i < 3; i++) {
        strncpy(out + i * cap, values[i].c_str(), cap - 1); out[i * cap + cap - 1] = 0;
    }
    return 0;
}

int braw_decode(BRAWClip* c, uint64_t frame, int scale, uint8_t* out, uint32_t cap, uint32_t* w, uint32_t* h) {
    if (!c) return -1;
    std::lock_guard<std::mutex> guard(c->lock);
    auto* ctx = new DecodeCtx();
    ctx->out = out; ctx->capacity = cap;
    ctx->scale = scale == 1 ? blackmagicRawResolutionScaleHalf : scale == 2 ? blackmagicRawResolutionScaleQuarter : scale == 3 ? blackmagicRawResolutionScaleEighth : blackmagicRawResolutionScaleFull;
    IBlackmagicRawJob* job = nullptr;
    HRESULT r = c->clip->CreateJobReadFrame(frame, &job);
    if (SUCCEEDED(r)) { job->SetUserData(ctx); r = job->Submit(); job->Release(); }
    if (FAILED(r)) { delete ctx; return -2; }
    std::unique_lock<std::mutex> lk(ctx->m);
    if (!ctx->cv.wait_for(lk, std::chrono::seconds(60), [&] { return ctx->done; })) return -3;   // délai dépassé : ctx abandonné (rare)
    HRESULT result = ctx->result;
    *w = ctx->width; *h = ctx->height;
    lk.unlock();
    delete ctx;
    return SUCCEEDED(result) ? 0 : -4;
}

int braw_audio_info(BRAWClip* c, uint32_t* ch, uint32_t* rate, uint32_t* bits, uint64_t* samples) {
    if (!c || !c->audio) return -1;
    if (FAILED(c->audio->GetAudioChannelCount(ch)) || FAILED(c->audio->GetAudioSampleRate(rate)) || FAILED(c->audio->GetAudioBitDepth(bits)) || FAILED(c->audio->GetAudioSampleCount(samples))) return -2;
    return 0;
}

int64_t braw_audio_read(BRAWClip* c, int64_t start, uint8_t* out, uint32_t cap, uint32_t maxSamples) {
    if (!c || !c->audio) return -1;
    uint32_t read = 0, bytes = 0;
    if (FAILED(c->audio->GetAudioSamples(start, out, cap, maxSamples, &read, &bytes))) return -2;
    return read;
}
