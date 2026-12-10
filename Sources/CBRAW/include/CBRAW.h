// Pont C vers le SDK Blackmagic RAW (C++/COM). Le SDK est chargé à l'exécution depuis BlackmagicRawAPI.framework.
#ifndef CBRAW_H
#define CBRAW_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct BRAWClip BRAWClip;

/// Ouvre un clip. `frameworkDirs` : dossiers (séparés par « : ») contenant BlackmagicRawAPI.framework, essayés dans l'ordre.
/// Retourne NULL si le framework est introuvable ou si le fichier est illisible.
BRAWClip* braw_open(const char* path, const char* frameworkDirs);
void braw_close(BRAWClip* clip);

/// Infos vidéo : taille, cadence, nombre d'images. Retourne 0 si réussi.
int braw_info(BRAWClip* clip, uint32_t* width, uint32_t* height, float* fps, uint64_t* frameCount);
/// Timecode de l'image (texte UTF-8 dans `out`). Retourne 0 si réussi.
int braw_timecode(BRAWClip* clip, uint64_t frame, char* out, uint32_t capacity);
/// Nom de la caméra (texte UTF-8). Retourne 0 si réussi.
int braw_camera(BRAWClip* clip, char* out, uint32_t capacity);

/// Une métadonnée de CLIP par sa clé brute du SDK (ex. "camera_type", "reel_name", "scene", "take",
/// "lens_type"), convertie en texte quel que soit son type réel (entier, flottant ou chaîne) - voir
/// CBRAW.cpp pour la liste des clés observées sur de vrais clips. Retourne 0 si la clé existe et a été
/// lue, -1 sinon (clé absente pour ce clip : caméra ou firmware qui ne l'écrit pas).
int braw_metadata_string(BRAWClip* clip, const char* key, char* out, uint32_t capacity);

/// ISO, vitesse d'obturation, ouverture : vivent sur l'image (voir CBRAW.cpp), pas sur le clip comme
/// `braw_metadata_string` ci-dessus. `frame` : numéro d'image à lire (0 suffit, ces réglages ne changent
/// normalement pas pendant un plan). `out` : au moins 3×`capacity` octets (un bloc de `capacity` par champ,
/// dans l'ordre iso/shutter/aperture ; chaîne vide si absente pour ce clip). Retourne 0 si la lecture a
/// réussi (même si un champ est resté vide), -1/-2/-3/-4 sur une erreur de lecture (comme braw_decode).
int braw_frame_camera_settings(BRAWClip* clip, uint64_t frame, char* out, uint32_t capacity);

/// Décode une image en BGRA 8 bits. `scale` : 0 pleine, 1 moitié, 2 quart, 3 huitième.
/// `out` doit contenir au moins largeur × hauteur × 4 octets de l'échelle choisie. Retourne 0 si réussi.
int braw_decode(BRAWClip* clip, uint64_t frame, int scale, uint8_t* out, uint32_t capacity, uint32_t* width, uint32_t* height);

/// Audio : retourne 0 s'il y a une piste audio.
int braw_audio_info(BRAWClip* clip, uint32_t* channels, uint32_t* sampleRate, uint32_t* bitDepth, uint64_t* sampleCount);
/// Lit jusqu'à `maxSamples` échantillons (PCM entrelacé) à partir de `start`. Retourne le nombre lu, ou -1.
int64_t braw_audio_read(BRAWClip* clip, int64_t start, uint8_t* out, uint32_t capacityBytes, uint32_t maxSamples);

#ifdef __cplusplus
}
#endif
#endif
