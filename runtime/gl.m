// GLES 1/2 imports go straight to Apple's OpenGL ES; EGL queries are answered from the app's GL view.
#import <OpenGLES/ES1/gl.h>
#import <OpenGLES/ES2/gl.h>
#import <OpenGLES/ES2/glext.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>
#import <stdio.h>
#import "bionic.h"
#import "elfload.h"

int game_surface_width = 1, game_surface_height = 1;

static void *b_eglGetCurrentDisplay(void) { return (void *)1; }
static void *b_eglGetCurrentSurface(int which) { (void)which; return (void *)1; }
static unsigned b_eglQuerySurface(void *dpy, void *surf, int attr, int *value) {
    (void)dpy; (void)surf;
    if (attr == 0x3057) { *value = game_surface_width; return 1; }    // EGL_WIDTH
    if (attr == 0x3056) { *value = game_surface_height; return 1; }   // EGL_HEIGHT
    *value = 0;
    return 1;
}
static void *b_eglGetProcAddress(const char *name) { return bionic_gl_resolve(name); }

// There is no window framebuffer on iOS: the screen is an FBO of the presenter (present.m). The engine's
// framebuffer 0 is that FBO, and reading the binding back gives 0 again.
unsigned present_fbo(void);
static void b_glBindFramebuffer(GLenum target, GLuint fb) { glBindFramebuffer(target, fb ? fb : present_fbo()); }
static void b_glGetIntegerv(GLenum p, GLint *v) {
    glGetIntegerv(p, v);
    static int logged;
    if (logged < 60 && p != GL_FRAMEBUFFER_BINDING) { logged++; elf_log("gl: glGetIntegerv(%#x) = %d", p, *v); }
    if (p == GL_FRAMEBUFFER_BINDING && *v == (GLint)present_fbo()) *v = 0;
    // iOS answers 0 here (ES 3 requires 16 and Apple GPUs do sample textures in vertex shaders); Android says 16+
    if (p == GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS && *v == 0 && !getenv("TDKR_VTF0")) *v = 16;
}
// Android GPUs offer GL_EXT_texture_format_BGRA8888 and the engine uploads its TGA textures as BGRA with it;
// without it the engine converts them itself on a path Android never runs. iOS has the same format as
// GL_APPLE_texture_format_BGRA8888, which wants GL_RGBA as the internal format.
static const GLubyte *b_glGetString(GLenum name) {
    const GLubyte *s = glGetString(name);
    if (name != GL_EXTENSIONS || !s) return s;
    static char ext[4096];
    if (!ext[0]) {
        // ES 3 has full NPOT support (Android drivers name it GL_OES_texture_npot)
        GLint major = 2;
        glGetIntegerv(0x821B /* GL_MAJOR_VERSION */, &major);
        snprintf(ext, sizeof ext, "%s%sGL_EXT_texture_format_BGRA8888%s", s, s[0] && s[strlen((const char *)s) - 1] == ' ' ? "" : " ",
                 // the set an Android phone reports, as far as ES 3 on iOS covers it (ETC1 = ETC2 RGB8, uploaded as such)
                 major >= 3 ? " GL_OES_texture_npot GL_OES_depth_texture GL_OES_depth24 GL_OES_rgb8_rgba8 GL_OES_element_index_uint"
                              " GL_OES_vertex_array_object GL_OES_texture_float GL_OES_compressed_ETC1_RGB8_texture" : "");
        if (getenv("TDKR_NODXT"))
            for (const char *drop[] = {"GL_EXT_texture_compression_s3tc ", "GL_EXT_texture_compression_dxt1 "}, **d = drop; d < drop + 2; d++) {
                char *at = strstr(ext, *d);
                if (at) memmove(at, at + strlen(*d), strlen(at + strlen(*d)) + 1);
            }
    }
    return (const GLubyte *)ext;
}
// ES 3 on iOS wants sized depth formats; Android drivers take the ES 2 OES_depth_texture style
// (GL_DEPTH_COMPONENT / GL_DEPTH_STENCIL with a type). Without this the engine's scene depth texture
// failed to create and the 3D world rendered without depth.
#define GL_DEPTH_STENCIL_OES 0x84F9
#define GL_UNSIGNED_INT_24_8_OES 0x84FA
static void b_glTexImage2D(GLenum t, GLint l, GLint ifmt, GLsizei w, GLsizei h, GLint b, GLenum fmt, GLenum type, const void *p) {
    if (ifmt == GL_BGRA_EXT) ifmt = GL_RGBA;
    if (ifmt == GL_DEPTH_COMPONENT)
        ifmt = type == GL_UNSIGNED_SHORT ? GL_DEPTH_COMPONENT16 : type == GL_FLOAT ? 0x8CAC /* DEPTH_COMPONENT32F */ : 0x81A6 /* DEPTH_COMPONENT24 */;
    else if (ifmt == GL_DEPTH_STENCIL_OES) ifmt = 0x88F0;   // GL_DEPTH24_STENCIL8
    glTexImage2D(t, l, ifmt, w, h, b, fmt, type, p);
    GLenum err = glGetError();
    static int n;
    if (err && n++ < 30) elf_log("gl: glTexImage2D(ifmt %#x, %dx%d, fmt %#x, type %#x) error %#x", ifmt, w, h, fmt, type, err);
}
// Shader problems are logged (the engine itself stays silent about them).
static void b_glCompileShader(GLuint sh) {
    glCompileShader(sh);
    GLint ok = 1;
    glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024] = "";
        glGetShaderInfoLog(sh, sizeof log, NULL, log);
        static int n;
        if (n++ < 30) elf_log("gl: shader %u failed to compile: %s", sh, log);
    }
}
static void b_glLinkProgram(GLuint pr) {
    glLinkProgram(pr);
    GLint ok = 1;
    glGetProgramiv(pr, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[1024] = "";
        glGetProgramInfoLog(pr, sizeof log, NULL, log);
        static int n;
        if (n++ < 30) elf_log("gl: program %u failed to link: %s", pr, log);
    }
}
// ETC1 textures (what the engine picks on Android) are valid ETC2 RGB8 data, which ES 3 on iOS decodes.
#define GL_ETC1_RGB8_OES 0x8D64
#define GL_COMPRESSED_RGB8_ETC2 0x9274
static void b_glCompressedTexImage2D(GLenum t, GLint l, GLenum f, GLsizei w, GLsizei h, GLint b, GLsizei n, const void *d) {
    glCompressedTexImage2D(t, l, f == GL_ETC1_RGB8_OES ? GL_COMPRESSED_RGB8_ETC2 : f, w, h, b, n, d);
}
static void b_glCompressedTexSubImage2D(GLenum t, GLint l, GLint x, GLint y, GLsizei w, GLsizei h, GLenum f, GLsizei n, const void *d) {
    glCompressedTexSubImage2D(t, l, x, y, w, h, f == GL_ETC1_RGB8_OES ? GL_COMPRESSED_RGB8_ETC2 : f, n, d);
}
static void b_glDeleteFramebuffers(GLsizei n, const GLuint *fbs) {
    for (GLsizei i = 0; i < n; i++) if (fbs[i] && fbs[i] != present_fbo()) glDeleteFramebuffers(1, &fbs[i]);
}

void *bionic_gl_resolve(const char *name) {
    if (!strcmp(name, "eglGetCurrentDisplay")) return (void *)b_eglGetCurrentDisplay;
    if (!strcmp(name, "eglGetCurrentSurface")) return (void *)b_eglGetCurrentSurface;
    if (!strcmp(name, "eglQuerySurface")) return (void *)b_eglQuerySurface;
    if (!strcmp(name, "eglGetProcAddress")) return (void *)b_eglGetProcAddress;
    if (!strcmp(name, "glBindFramebuffer")) return (void *)b_glBindFramebuffer;
    if (!strcmp(name, "glGetIntegerv")) return (void *)b_glGetIntegerv;
    if (!strcmp(name, "glDeleteFramebuffers")) return (void *)b_glDeleteFramebuffers;
    if (!strcmp(name, "glGetString")) return (void *)b_glGetString;
    if (!strcmp(name, "glCompressedTexImage2D")) return (void *)b_glCompressedTexImage2D;
    if (!strcmp(name, "glCompressedTexSubImage2D")) return (void *)b_glCompressedTexSubImage2D;
    if (!strcmp(name, "glCompileShader")) return (void *)b_glCompileShader;
    if (!strcmp(name, "glLinkProgram")) return (void *)b_glLinkProgram;
    if (!strcmp(name, "glTexImage2D")) return (void *)b_glTexImage2D;
    if (strncmp(name, "gl", 2) != 0) return NULL;
    void *p = dlsym(RTLD_DEFAULT, name);
    if (!p) {   // OES-suffixed ES1 extensions on iOS
        char alt[128];
        snprintf(alt, sizeof alt, "%sOES", name);
        p = dlsym(RTLD_DEFAULT, alt);
    }
    size_t n = strlen(name);
    if (!p && n > 3 && (!strcmp(name + n - 3, "OES") || !strcmp(name + n - 3, "EXT"))) {   // extensions that are core in ES 3
        char alt[128];
        snprintf(alt, sizeof alt, "%.*s", (int)(n - 3), name);
        p = dlsym(RTLD_DEFAULT, alt);
    }
    if (!p) elf_log("gl: %s not available", name);
    return p;
}
