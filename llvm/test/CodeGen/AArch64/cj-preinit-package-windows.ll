; RUN: llc -O2 -mtriple=aarch64-pc-windows-msvc < %s | FileCheck %s --check-prefix=WIN
; RUN: llc -O2 -mtriple=aarch64-pc-windows-msvc -filetype=obj < %s | llvm-objdump -d -r - | FileCheck %s --check-prefix=WINOBJ
; RUN: llc -O2 -mtriple=aarch64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=LINUX

declare void @CJ_MRT_PreInitializePackage(i8*)

define void @preinit_test() gc "cangjie" {
; WIN-LABEL: preinit_test:
; WIN:       adrp x0, __CJMetadataStart
; WIN-NEXT:  add x0, x0, :lo12:__CJMetadataStart
; WIN-NEXT:  ldr x0, [x0]
; WIN-NEXT:  bl CJ_MRT_PreInitializePackage
; WINOBJ-LABEL: <preinit_test>:
; WINOBJ:       adrp x0,
; WINOBJ:       IMAGE_REL_ARM64_PAGEBASE_REL21 __CJMetadataStart
; WINOBJ:       add x0, x0,
; WINOBJ:       IMAGE_REL_ARM64_PAGEOFFSET_12A __CJMetadataStart
; WINOBJ:       ldr x0, [x0]
; WINOBJ:       bl
; WINOBJ:       IMAGE_REL_ARM64_BRANCH26 CJ_MRT_PreInitializePackage
; LINUX-LABEL: preinit_test:
; LINUX:       adrp x0, __CJMetadataStart
; LINUX-NEXT:  add x0, x0, :lo12:__CJMetadataStart
; LINUX-NEXT:  bl CJ_MRT_PreInitializePackage
entry:
  call void @CJ_MRT_PreInitializePackage(i8* null)
  ret void
}
