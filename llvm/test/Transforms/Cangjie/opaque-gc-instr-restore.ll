; RUN: opt --opaque-pointers -passes=cj-gcinstr-restore -verify-each -S %s | FileCheck %s
; RUN: opt --opaque-pointers -passes=cj-gcinstr-replace -verify-each -S %s | FileCheck %s --check-prefix=REPLACE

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

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

define ptr addrspace(1) @read_barrier(ptr %raw) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @read_barrier(
; REPLACE: load ptr addrspace(1), ptr addrspace(1) %field{{.*}}!GC_Read_Ref_IID
  %base = addrspacecast ptr %raw to ptr addrspace(1)
  %field = getelementptr i8, ptr addrspace(1) %base, i64 8
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %base, ptr addrspace(1) %field)
  ret ptr addrspace(1) %ref
}
