; RUN: opt --opaque-pointers -passes=cj-gcinstr-restore -verify-each -S %s | FileCheck %s

; Restore the base from AS0 while retaining the managed field address.
; CHECK-LABEL: define ptr addrspace(1) @read(
; CHECK: %field = getelementptr
; CHECK: [[BASE:%.*]] = addrspacecast ptr %raw to ptr addrspace(1)
; CHECK: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[BASE]], ptr addrspace(1) %field)
define ptr addrspace(1) @read(ptr %raw) gc "cangjie" {
  %base = addrspacecast ptr %raw to ptr addrspace(1)
  %field = getelementptr i8, ptr addrspace(1) %base, i64 8
  %ref = load ptr addrspace(1), ptr addrspace(1) %field
  ret ptr addrspace(1) %ref
}
