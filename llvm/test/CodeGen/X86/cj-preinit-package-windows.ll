; RUN: llc -O2 -mtriple=x86_64-pc-windows-gnu < %s | FileCheck %s --check-prefix=WIN
; RUN: llc -O2 -mtriple=x86_64-pc-linux-gnu < %s | FileCheck %s --check-prefix=LINUX

declare void @CJ_MRT_PreInitializePackage(i8*)

define void @preinit_test() gc "cangjie" {
; WIN-LABEL: preinit_test:
; WIN:       leaq __CJMetadataStart(%rip), %rcx
; WIN-NEXT:  movq (%rcx), %rcx
; WIN-NEXT:  callq CJ_MRT_PreInitializePackage
; LINUX-LABEL: preinit_test:
; LINUX:       leaq __CJMetadataStart(%rip), %rdi
; LINUX-NEXT:  callq CJ_MRT_PreInitializePackage
entry:
  call void @CJ_MRT_PreInitializePackage(i8* null)
  ret void
}
