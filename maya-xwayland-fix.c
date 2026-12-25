/*
 * Maya 2024/2025 on XWayland + NVIDIA GLX:
 *
 * 1. QmayaGLWidget creates the Qt window with a GLX visual that has no stencil
 *    and no multisampling (whatever Qt's qglx_findConfig returns first for the
 *    window's QSurfaceFormat), while its raw QmayaGLContext is created from a
 *    glXChooseVisual() request for stencil=8 + samples=4.  Under XWayland
 *    glXMakeCurrent() rejects the mismatched FBConfigs, Maya ignores the
 *    failure, and OGS renders into Qt's still-current context (FBOs are not
 *    shared -> black DOF, missing HUD/gizmos, broken picking).  Strip
 *    GLX_STENCIL_SIZE / GLX_SAMPLE_BUFFERS_ARB / GLX_SAMPLES_ARB from
 *    glXChooseVisual() requests so Maya's raw contexts match the Qt window.
 *
 * 2. QmayaGLWidgets in floating windows (Graph Editor, Arnold RenderView) use
 *    a 32-bit ARGB QSurfaceFormat with no explicit GLX_DOUBLEBUFFER constraint.
 *    glXChooseFBConfig() lists single-buffered configs first, so Qt picks the
 *    single-buffered ARGB visual 0x248 (FBConfig 151).  Maya then calls
 *    glXSwapBuffers() on a single-buffered drawable; under XWayland + NVIDIA
 *    the new frames are rendered into the GL front buffer but XWayland stops
 *    presenting them, leaving the window frozen on an old frame or black.
 *    Keep only double-buffered configs for window selections that did not
 *    explicitly ask for single buffering, so Qt chooses the double-buffered
 *    ARGB visual 0x246 (FBConfig 149) and swaps present normally.
 *
 * 3. Maya 2024 (Qt 5) already works without the glXChooseVisual override;
 *    stripping its stencil request breaks Qt's QGLXContext creation.  Detect
 *    the loaded Qt major version via qVersion() and leave glXChooseVisual()
 *    untouched on Qt 5, so only the glXChooseFBConfig fix remains active.
 */
#define _GNU_SOURCE
#include <GL/glx.h>
#include <GL/glxext.h>
#include <X11/Xlib.h>
#include <dlfcn.h>

typedef XVisualInfo *(*ChooseVisualFn)(Display *, int, int *);
typedef GLXFBConfig *(*ChooseFBConfigFn)(Display *, int, const int *, int *);
typedef const char *(*QVersionFn)(void);

static int qt_major(void)
{
    static int major = 0;
    if (major == 0) {
        QVersionFn qversion = (QVersionFn)dlsym(RTLD_DEFAULT, "qVersion");
        if (qversion != NULL) {
            const char *version = qversion();
            if (version != NULL && version[0] >= '0' && version[0] <= '9')
                major = version[0] - '0';
        }
    }
    return major;
}

XVisualInfo *glXChooseVisual(Display *dpy, int screen, int *attribs)
{
    static ChooseVisualFn real = NULL;
    if (!real)
        real = (ChooseVisualFn)dlsym(RTLD_NEXT, "glXChooseVisual");

    if (qt_major() == 5)
        return real(dpy, screen, attribs);

    int filtered[128];
    int n = 0;
    if (attribs != NULL) {
        for (int i = 0; attribs[i] != None && i < 120; ) {
            const int token = attribs[i];
            if (token == GLX_STENCIL_SIZE ||
                token == GLX_SAMPLE_BUFFERS_ARB ||
                token == GLX_SAMPLES_ARB) {
                i += 2;
                continue;
            }
            filtered[n++] = token;
            if (token == GLX_RGBA || token == GLX_DOUBLEBUFFER ||
                token == GLX_STEREO || token == GLX_USE_GL) {
                i += 1;
            } else if (attribs[i + 1] == None) {
                filtered[n++] = 0;
                i += 1;
            } else {
                filtered[n++] = attribs[i + 1];
                i += 2;
            }
        }
        filtered[n] = None;
        attribs = filtered;
    }
    return real(dpy, screen, attribs);
}

GLXFBConfig *glXChooseFBConfig(Display *dpy, int screen, const int *attribs,
                               int *nelements)
{
    static ChooseFBConfigFn real = NULL;
    if (!real)
        real = (ChooseFBConfigFn)dlsym(RTLD_NEXT, "glXChooseFBConfig");

    GLXFBConfig *configs = real(dpy, screen, attribs, nelements);
    if (configs == NULL || nelements == NULL || *nelements <= 0)
        return configs;

    int explicit_doublebuffer = -1;
    int drawable_type = GLX_WINDOW_BIT;
    if (attribs != NULL) {
        for (int i = 0; attribs[i] != None && i < 120; i += 2) {
            if (attribs[i] == GLX_DOUBLEBUFFER)
                explicit_doublebuffer = attribs[i + 1];
            else if (attribs[i] == GLX_DRAWABLE_TYPE)
                drawable_type = attribs[i + 1];
        }
    }
    if (explicit_doublebuffer == 0 ||
        (drawable_type & GLX_WINDOW_BIT) == 0)
        return configs;

    const int count = *nelements;
    int kept = 0;
    for (int i = 0; i < count; i++) {
        int doublebuffer = 0;
        if (glXGetFBConfigAttrib(dpy, configs[i], GLX_DOUBLEBUFFER,
                                 &doublebuffer) == 0 &&
            doublebuffer != 0) {
            configs[kept++] = configs[i];
        }
    }
    if (kept > 0)
        *nelements = kept;
    return configs;
}
