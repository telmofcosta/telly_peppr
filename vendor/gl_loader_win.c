/*
 * OpenGL entry points newer than 1.1, for Windows.
 *
 * opengl32.dll exports only the OpenGL 1.1 functions. Everything newer comes
 * from the graphics driver and has to be looked up with wglGetProcAddress
 * while an OpenGL context is current. This file defines, under their real
 * names, the functions in src/gui/bindings/gl.cr that are newer than 1.1.
 * Each one looks up the driver's function on its first call and calls it, so
 * the Crystal bindings stay the same on every OS.
 *
 * Built into vendor/lib/libglloader.a on Windows only (make/windows.mk) and
 * linked before opengl32.
 *
 * The types are declared here rather than taken from <GL/gl.h>, whose
 * declarations of some of these functions would clash with the definitions.
 */

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <windows.h>

typedef unsigned int GLenum;
typedef unsigned int GLuint;
typedef int GLint;
typedef int GLsizei;
typedef unsigned char GLboolean;
typedef char GLchar;
typedef ptrdiff_t GLsizeiptr;

/* wglGetProcAddress returns NULL for a function the driver lacks; some drivers
 * return 1, 2, 3 or -1 instead. */
static void *gl_loader_lookup(const char *name) {
  void *proc = (void *)wglGetProcAddress(name);
  if (proc == NULL || proc == (void *)1 || proc == (void *)2 ||
      proc == (void *)3 || proc == (void *)-1) {
    fprintf(stderr, "OpenGL: the driver does not provide %s\n", name);
    abort();
  }
  return proc;
}

/* GL_FN(return type, name, (parameters), (arguments)) defines `name`, which
 * looks up the driver's function once and then calls it. */
#define GL_FN(ret, name, params, args)                                      \
  typedef ret(APIENTRY *name##_proc) params;                                \
  static name##_proc name##_ptr;                                            \
  ret APIENTRY name params {                                                \
    if (name##_ptr == NULL) name##_ptr = (name##_proc)gl_loader_lookup(#name); \
    return name##_ptr args;                                                 \
  }

/* Textures */
GL_FN(void, glActiveTexture, (GLenum texture), (texture))
GL_FN(void, glBindSampler, (GLuint unit, GLuint sampler), (unit, sampler))

/* Framebuffers */
GL_FN(void, glGenFramebuffers, (GLsizei n, GLuint *framebuffers), (n, framebuffers))
GL_FN(void, glDeleteFramebuffers, (GLsizei n, const GLuint *framebuffers), (n, framebuffers))
GL_FN(void, glBindFramebuffer, (GLenum target, GLuint framebuffer), (target, framebuffer))
GL_FN(void, glFramebufferTexture2D,
      (GLenum target, GLenum attachment, GLenum textarget, GLuint texture, GLint level),
      (target, attachment, textarget, texture, level))
GL_FN(GLenum, glCheckFramebufferStatus, (GLenum target), (target))

/* VAO/VBO */
GL_FN(void, glGenVertexArrays, (GLsizei n, GLuint *arrays), (n, arrays))
GL_FN(void, glDeleteVertexArrays, (GLsizei n, const GLuint *arrays), (n, arrays))
GL_FN(void, glBindVertexArray, (GLuint array), (array))
GL_FN(void, glGenBuffers, (GLsizei n, GLuint *buffers), (n, buffers))
GL_FN(void, glDeleteBuffers, (GLsizei n, const GLuint *buffers), (n, buffers))
GL_FN(void, glBindBuffer, (GLenum target, GLuint buffer), (target, buffer))
GL_FN(void, glBufferData,
      (GLenum target, GLsizeiptr size, const void *data, GLenum usage),
      (target, size, data, usage))
GL_FN(void, glVertexAttribPointer,
      (GLuint index, GLint size, GLenum type, GLboolean normalized, GLsizei stride,
       const void *pointer),
      (index, size, type, normalized, stride, pointer))
GL_FN(void, glEnableVertexAttribArray, (GLuint index), (index))

/* Shaders */
GL_FN(GLuint, glCreateShader, (GLenum type), (type))
GL_FN(void, glDeleteShader, (GLuint shader), (shader))
GL_FN(void, glShaderSource,
      (GLuint shader, GLsizei count, const GLchar *const *string, const GLint *length),
      (shader, count, string, length))
GL_FN(void, glCompileShader, (GLuint shader), (shader))
GL_FN(void, glGetShaderiv, (GLuint shader, GLenum pname, GLint *params), (shader, pname, params))
GL_FN(void, glGetShaderInfoLog,
      (GLuint shader, GLsizei bufSize, GLsizei *length, GLchar *infoLog),
      (shader, bufSize, length, infoLog))
GL_FN(GLuint, glCreateProgram, (void), ())
GL_FN(void, glDeleteProgram, (GLuint program), (program))
GL_FN(void, glAttachShader, (GLuint program, GLuint shader), (program, shader))
GL_FN(void, glBindAttribLocation,
      (GLuint program, GLuint index, const GLchar *name), (program, index, name))
GL_FN(void, glLinkProgram, (GLuint program), (program))
GL_FN(void, glGetProgramiv, (GLuint program, GLenum pname, GLint *params), (program, pname, params))
GL_FN(void, glGetProgramInfoLog,
      (GLuint program, GLsizei bufSize, GLsizei *length, GLchar *infoLog),
      (program, bufSize, length, infoLog))
GL_FN(void, glUseProgram, (GLuint program), (program))
GL_FN(GLint, glGetUniformLocation, (GLuint program, const GLchar *name), (program, name))
GL_FN(void, glUniform1i, (GLint location, GLint v0), (location, v0))
