; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: split-file %s %t

; Negative tests: ordinary unmanaged callers (no gc "cangjie") keep normal calls
; on x86-64, AArch64, unsupported OSes (FreeBSD), and 32-bit x86 (i386).
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/unmanaged.ll | FileCheck %s --check-prefix=X64-UNMANAGED
; RUN: llc -mtriple=x86_64-unknown-freebsd -O2 -verify-machineinstrs < %t/unmanaged.ll | FileCheck %s --check-prefix=X64-UNMANAGED
; RUN: llc -mtriple=i386-unknown-linux-gnu -O2 -verify-machineinstrs < %t/unmanaged.ll | FileCheck %s --check-prefix=I386-UNMANAGED
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/unmanaged.ll | FileCheck %s --check-prefix=ARM64-UNMANAGED
; RUN: llc -mtriple=aarch64-unknown-freebsd -O2 -verify-machineinstrs < %t/unmanaged.ll | FileCheck %s --check-prefix=ARM64-UNMANAGED

; Negative test: unmanaged CJ_MCC_StackCheck (without "cj-stack-check") stays
; lowered to a real call in CGProfilePass.
; RUN: opt -passes=cg-profile -mtriple=x86_64-unknown-linux-gnu -S < %t/unmanaged.ll | FileCheck %s --check-prefix=CGP-UNMANAGED

; Negative tests: incompatible prototypes stay ordinary calls even in gc "cangjie".
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/bad-proto.ll | FileCheck %s --check-prefix=X64-BADPROTO
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/bad-proto.ll | FileCheck %s --check-prefix=ARM64-BADPROTO

; Negative test: unsupported OS does not silently drop managed CJ_MRT_PreInitializePackage.
; RUN: llc -mtriple=x86_64-unknown-freebsd -O2 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=X64-FREEBSD
; RUN: llc -mtriple=aarch64-unknown-freebsd -O2 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=ARM64-FREEBSD

; Positive tests: real managed Cangjie calls expand cleanly on x86-64 and AArch64,
; and tail calls to CJ_MCC_NewObject / CJ_MRT_PreInitializePackage remain valid.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=X64-MANAGED
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O0 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=X64-O0
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=ARM64-MANAGED
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O0 -verify-machineinstrs < %t/managed.ll | FileCheck %s --check-prefix=ARM64-O0

;--- unmanaged.ll
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MRT_PreInitializePackage(ptr)
declare void @CJ_MCC_StackCheck()
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare void @CJ_MCC_HandleSafepoint()

; CGP-UNMANAGED: !{ptr @unmanaged_stackcheck, ptr @CJ_MCC_StackCheck, i64 16}

; X64-UNMANAGED-LABEL: unmanaged_newobj:
; X64-UNMANAGED-NOT:   %r15
; X64-UNMANAGED-NOT:   NewObjectSlowPath
; X64-UNMANAGED:       callq CJ_MCC_NewObject
; X64-UNMANAGED:       retq
; I386-UNMANAGED-LABEL: unmanaged_newobj:
; I386-UNMANAGED-NOT:   %r15
; I386-UNMANAGED-NOT:   callq
; I386-UNMANAGED:       calll CJ_MCC_NewObject
; I386-UNMANAGED:       retl
; ARM64-UNMANAGED-LABEL: unmanaged_newobj:
; ARM64-UNMANAGED-NOT:   x28
; ARM64-UNMANAGED-NOT:   NewObjFastPath
; ARM64-UNMANAGED:       bl CJ_MCC_NewObject
; ARM64-UNMANAGED:       ret
define ptr addrspace(1) @unmanaged_newobj(ptr %a, i32 %b) {
  %r = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %a, i32 %b)
  ret ptr addrspace(1) %r
}

; X64-UNMANAGED-LABEL: unmanaged_preinit:
; X64-UNMANAGED-NOT:   __CJMetadataStart
; X64-UNMANAGED:       callq CJ_MRT_PreInitializePackage
; X64-UNMANAGED:       retq
; I386-UNMANAGED-LABEL: unmanaged_preinit:
; I386-UNMANAGED-NOT:   __CJMetadataStart
; I386-UNMANAGED:       calll CJ_MRT_PreInitializePackage
; I386-UNMANAGED:       retl
; ARM64-UNMANAGED-LABEL: unmanaged_preinit:
; ARM64-UNMANAGED-NOT:   __CJMetadataStart
; ARM64-UNMANAGED:       bl CJ_MRT_PreInitializePackage
; ARM64-UNMANAGED:       ret
define void @unmanaged_preinit(ptr %p) {
  call void @CJ_MRT_PreInitializePackage(ptr %p)
  ret void
}

; X64-UNMANAGED-LABEL: unmanaged_stackcheck:
; X64-UNMANAGED-NOT:   %r15
; X64-UNMANAGED-NOT:   stack.overflow
; X64-UNMANAGED:       callq CJ_MCC_StackCheck
; X64-UNMANAGED:       retq
; I386-UNMANAGED-LABEL: unmanaged_stackcheck:
; I386-UNMANAGED-NOT:   %r15
; I386-UNMANAGED:       calll CJ_MCC_StackCheck
; I386-UNMANAGED:       retl
; ARM64-UNMANAGED-LABEL: unmanaged_stackcheck:
; ARM64-UNMANAGED-NOT:   x28
; ARM64-UNMANAGED-NOT:   stack.check.end
; ARM64-UNMANAGED:       bl CJ_MCC_StackCheck
; ARM64-UNMANAGED:       ret
define void @unmanaged_stackcheck() !prof !0 {
  call void @CJ_MCC_StackCheck()
  ret void
}

; X64-UNMANAGED-LABEL: unmanaged_throw:
; X64-UNMANAGED:       callq CJ_MCC_ThrowException
; X64-UNMANAGED:       retq
; ARM64-UNMANAGED-LABEL: unmanaged_throw:
; ARM64-UNMANAGED:       bl CJ_MCC_ThrowException
; ARM64-UNMANAGED:       ret
define void @unmanaged_throw(ptr addrspace(1) %e) {
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %e)
  ret void
}

; X64-UNMANAGED-LABEL: CJ_Safepoint_Stub:
; X64-UNMANAGED-NOT:   %r15
; X64-UNMANAGED:       callq CJ_MCC_HandleSafepoint
; X64-UNMANAGED:       retq
; ARM64-UNMANAGED-LABEL: CJ_Safepoint_Stub:
; ARM64-UNMANAGED-NOT:   x28
; ARM64-UNMANAGED:       bl CJ_MCC_HandleSafepoint
; ARM64-UNMANAGED:       ret
define void @CJ_Safepoint_Stub() {
  call void @CJ_MCC_HandleSafepoint()
  ret void
}

; Unmanaged modules must not emit CJ stackmap sections from ordinary calls.
; X64-UNMANAGED-NOT:   cjmeta_stackmap
; ARM64-UNMANAGED-NOT: cjmeta_stackmap

!0 = !{!"function_entry_count", i64 16}

;--- bad-proto.ll
declare i64 @CJ_MCC_NewObject(double)
declare i32 @CJ_MRT_PreInitializePackage(i32, i32)
declare i32 @CJ_MCC_StackCheck(i32)
declare i32 @CJ_MCC_ThrowException(i32, i32)

; X64-BADPROTO-LABEL: bad_newobj:
; X64-BADPROTO-NOT:   NewObjectSlowPath
; X64-BADPROTO:       callq CJ_MCC_NewObject
; ARM64-BADPROTO-LABEL: bad_newobj:
; ARM64-BADPROTO-NOT:   NewObjFastPath
; ARM64-BADPROTO:       bl CJ_MCC_NewObject
define i64 @bad_newobj(double %x) gc "cangjie" {
  %r = call i64 @CJ_MCC_NewObject(double %x)
  ret i64 %r
}

; X64-BADPROTO-LABEL: bad_preinit:
; X64-BADPROTO-NOT:   __CJMetadataStart
; X64-BADPROTO:       callq CJ_MRT_PreInitializePackage
; ARM64-BADPROTO-LABEL: bad_preinit:
; ARM64-BADPROTO-NOT:   __CJMetadataStart
; ARM64-BADPROTO:       bl CJ_MRT_PreInitializePackage
define i32 @bad_preinit(i32 %a, i32 %b) gc "cangjie" {
  %r = call i32 @CJ_MRT_PreInitializePackage(i32 %a, i32 %b)
  ret i32 %r
}

; X64-BADPROTO-LABEL: bad_stackcheck:
; X64-BADPROTO-NOT:   stack.overflow
; X64-BADPROTO:       callq CJ_MCC_StackCheck
; ARM64-BADPROTO-LABEL: bad_stackcheck:
; ARM64-BADPROTO-NOT:   stack.check.end
; ARM64-BADPROTO:       bl CJ_MCC_StackCheck
define i32 @bad_stackcheck(i32 %x) gc "cangjie" {
  %r = call i32 @CJ_MCC_StackCheck(i32 %x)
  ret i32 %r
}

; X64-BADPROTO-LABEL: bad_throw:
; X64-BADPROTO:       callq CJ_MCC_ThrowException
; ARM64-BADPROTO-LABEL: bad_throw:
; ARM64-BADPROTO:       bl CJ_MCC_ThrowException
define i32 @bad_throw(i32 %a, i32 %b) gc "cangjie" {
  %r = call i32 @CJ_MCC_ThrowException(i32 %a, i32 %b)
  ret i32 %r
}

;--- managed.ll
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MRT_PreInitializePackage(ptr)
declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @CJ_MCC_ThrowException(ptr addrspace(1)) noreturn

; X64-MANAGED-LABEL: managed_newobj:
; X64-MANAGED:       movq (%r15), %rdx
; X64-MANAGED:       callq CJ_MCC_NewObject
; X64-MANAGED:       retq
; X64-O0-LABEL:      managed_newobj:
; X64-O0-NOT:        NewObjectSlowPath
; X64-O0:            callq CJ_MCC_NewObject
; ARM64-MANAGED-LABEL: managed_newobj:
; ARM64-MANAGED:     ldr x2, [x28]
; ARM64-MANAGED:     bl CJ_MCC_NewObject
; ARM64-MANAGED:     ret
; ARM64-O0-LABEL:    managed_newobj:
; ARM64-O0-NOT:      NewObjFastPath
; ARM64-O0:          bl CJ_MCC_NewObject
define ptr addrspace(1) @managed_newobj(ptr %ti) gc "cangjie" {
  %r = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %ti, i32 24)
  ret ptr addrspace(1) %r
}

; Tail call to CJ_MCC_NewObject must emit a tail jump, never fall off the end.
; X64-MANAGED-LABEL: managed_newobj_tail:
; X64-MANAGED-NOT:   NewObjectSlowPath
; X64-MANAGED:       jmp CJ_MCC_NewObject
; ARM64-MANAGED-LABEL: managed_newobj_tail:
; ARM64-MANAGED-NOT: NewObjFastPath
; ARM64-MANAGED:     b CJ_MCC_NewObject
define ptr addrspace(1) @managed_newobj_tail(ptr %ti) gc "cangjie" {
  %r = tail call ptr addrspace(1) @CJ_MCC_NewObject(ptr %ti, i32 24)
  ret ptr addrspace(1) %r
}

; X64-MANAGED-LABEL: managed_preinit_tail:
; X64-MANAGED:       leaq __CJMetadataStart(%rip), %rdi
; X64-MANAGED-NEXT:  callq CJ_MRT_PreInitializePackage
; X64-MANAGED:       retq
; X64-FREEBSD-LABEL: managed_preinit_tail:
; X64-FREEBSD-NOT:   __CJMetadataStart
; X64-FREEBSD:       jmp CJ_MRT_PreInitializePackage
; ARM64-MANAGED-LABEL: managed_preinit_tail:
; ARM64-MANAGED:     adrp x0, __CJMetadataStart
; ARM64-MANAGED:     bl CJ_MRT_PreInitializePackage
; ARM64-MANAGED:     ret
; ARM64-FREEBSD-LABEL: managed_preinit_tail:
; ARM64-FREEBSD-NOT: __CJMetadataStart
; ARM64-FREEBSD:     b CJ_MRT_PreInitializePackage
define void @managed_preinit_tail() gc "cangjie" {
  tail call void @CJ_MRT_PreInitializePackage(ptr null)
  ret void
}

; X64-MANAGED-LABEL: managed_stackcheck:
; X64-MANAGED:       cmpq 40(%r15), %rsp
; X64-MANAGED-NEXT:  jbe {{.*}}stack.overflow
; ARM64-MANAGED-LABEL: managed_stackcheck:
; ARM64-MANAGED:     ldr x9, [x28, #40]
; ARM64-MANAGED:     b.hi {{.*}}stack.check.end
define void @managed_stackcheck() gc "cangjie" {
  %buf = alloca [128 x i8], align 16
  store volatile i8 0, ptr %buf
  call void @CJ_MCC_StackCheck()
  ret void
}

; X64-MANAGED-LABEL: managed_throw:
; X64-MANAGED:       callq CJ_MCC_ThrowException
; ARM64-MANAGED-LABEL: managed_throw:
; ARM64-MANAGED:     bl CJ_MCC_ThrowException
define void @managed_throw(ptr addrspace(1) %e) gc "cangjie" {
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %e)
  unreachable
}
