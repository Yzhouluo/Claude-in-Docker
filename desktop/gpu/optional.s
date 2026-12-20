# WSL2 does not provide CUDA-EGL interop. Pixelflux resolves both symbols
# even with Xvfb. Report CUDA_ERROR_NOT_SUPPORTED for these two APIs only.
.text
.macro absent name
.globl \name
.type \name,@function
\name:
    mov $801, %eax
    ret
.size \name, .-\name
.endm
absent cuGraphicsEGLRegisterImage
absent cuGraphicsResourceGetMappedEglFrame
.section .note.GNU-stack,"",@progbits
