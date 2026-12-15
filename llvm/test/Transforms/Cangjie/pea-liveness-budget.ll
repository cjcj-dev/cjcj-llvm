; RUN: %python %S/Inputs/pea-liveness-budget.py %s > %t.ll
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %t.ll | FileCheck %s --check-prefixes=SMALL,LARGE
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-pea-max-liveness-facts=5 -S %s | FileCheck %s --check-prefix=SMALL
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-pea-max-liveness-facts=4 -S %s | FileCheck %s --check-prefix=LIMIT
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-pea-max-blocks=2 -S %s | FileCheck %s --check-prefix=LIMIT

target datalayout = "e-p:64:64-p1:64:64-i64:64"

%Scalar = type { i64 }
@object.ti = external global i8, !RelatedType !0
!0 = !{%Scalar undef}

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)

; Two stores, two values reaching the loop (including its backedge) and
; only %other reaching the exit after the overwrite cost five facts.
; At the limit, PEA can promote %object but must keep %other on the heap.
; SMALL-LABEL: define ptr addrspace(1) @small(
; SMALL: alloca { ptr, %Scalar }
; SMALL-NOT: %object = call
; SMALL: %other = call ptr addrspace(1) @CJ_MCC_NewObject
; LIMIT-LABEL: define ptr addrspace(1) @small(
; LIMIT: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; LIMIT: %other = call ptr addrspace(1) @CJ_MCC_NewObject
define ptr addrspace(1) @small(i1 %again) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %other = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %slot = alloca ptr addrspace(1)
  store ptr addrspace(1) %object, ptr %slot
  br label %loop

loop:
  store ptr addrspace(1) %other, ptr %slot
  br i1 %again, label %loop, label %exit

exit:
  %value = load ptr addrspace(1), ptr %slot
  ret ptr addrspace(1) %value
}

; One new offset per block gives quadratic reaching definitions.
; LARGE-LABEL: define ptr addrspace(1) @large(
; LARGE: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; LARGE: %other = call ptr addrspace(1) @CJ_MCC_NewObject
