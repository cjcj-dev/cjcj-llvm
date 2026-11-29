; RUN: llc --cangjie-pipeline -stop-after=finalize-isel -verify-machineinstrs %s -o - | FileCheck %s
target triple = "x86_64-unknown-linux-gnu"

; A callsite readonly attribute is not a machine memory dependency. Inspect
; the actual selected instruction, before register allocation or scheduling.
; CHECK-LABEL: name:{{ *}}dependency
; CHECK: INLINEASM &"movq {{.*}}(%r15), $0", {{[0-9]+}} /* mayload {{.*}}/* mem:m */
define void @dependency(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  ret void
}
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
!0 = !{}
