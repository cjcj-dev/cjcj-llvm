; RUN: llc -mtriple=i686-unknown-linux-gnu -O2 -stop-after=finalize-isel %s -o - | FileCheck %s

; Statepoint operands are i64 while pointers and their indices are 32 bits
; wide. The field offset and the -1 whole-alloca marker must be extended to the
; operand type, and a statepoint without a result must not build an
; out-of-range pointer constant.

%record = type { i32, ptr addrspace(1), ptr addrspace(1) }

declare void @foo(ptr)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; CHECK-LABEL: name: struct_live
; CHECK: STATEPOINT {{.*}} 2, 2, 0, -1, 0, 4, 2, 0, csr_32
define void @struct_live(ptr addrspace(1) %p) gc "cangjie" {
entry:
  %a = alloca %record, align 4
  %f1 = getelementptr inbounds %record, ptr %a, i32 0, i32 1
  store ptr addrspace(1) %p, ptr %f1, align 4
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @foo, i32 1, i32 0, ptr %a, i32 0, i32 0) [ "struct-live"(ptr %a, ptr %f1) ]
  ret void
}
