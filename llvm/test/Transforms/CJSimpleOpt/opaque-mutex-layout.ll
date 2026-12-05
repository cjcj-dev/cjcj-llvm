; RUN: opt --opaque-pointers -passes=cj-simple-opt -verify-each -S %s | FileCheck %s

; Runtime offsets are measured in bytes, regardless of the named mutex layout.
%Mutex = type { i64, i64, i64, i64 }
declare void @CJ_MCC_MutexLock(ptr addrspace(1))
define void @lock(ptr addrspace(1) %m) gc "cangjie" {
  call void @CJ_MCC_MutexLock(ptr addrspace(1) %m)
  ret void
}
; CHECK-LABEL: define internal void @CJMutexLockStub(
; CHECK: getelementptr i8, ptr addrspace(1) %0, i32 8
; CHECK: [[COUNT:%.*]] = getelementptr i8, ptr addrspace(1) %0, i32 16
; CHECK: [[STATE:%.*]] = getelementptr i8, ptr addrspace(1) %0, i32 24
; CHECK: cmpxchg ptr addrspace(1) [[STATE]], i64 0, i64 4
; CHECK: load i64, ptr addrspace(1) [[COUNT]]
