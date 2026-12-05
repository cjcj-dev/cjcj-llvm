; RUN: opt -opaque-pointers --cangjie-pipeline -passes=cj-devirtual-opt -S %s | FileCheck %s

@Base.ti = external global i8 #0
attributes #0 = { "CFileKlass" }
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @overwrite(ptr)
declare i1 @CJ_MCC_IsSubType(ptr, ptr)

; CHECK-LABEL: @overwritten(
; CHECK: %result = call i1 @CJ_MCC_IsSubType
define i1 @overwritten() {
  %slot = alloca ptr addrspace(1)
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Base.ti, i32 16)
  store ptr addrspace(1) %obj, ptr %slot
  call void @overwrite(ptr %slot)
  %ref = load ptr addrspace(1), ptr %slot
  %ti = load ptr, ptr addrspace(1) %ref
  %result = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Base.ti)
  ret i1 %result
}

; CHECK-LABEL: @direct_store(
; CHECK: ret i1 true
define i1 @direct_store() {
  %slot = alloca ptr addrspace(1)
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Base.ti, i32 16)
  store ptr addrspace(1) %obj, ptr %slot
  %ref = load ptr addrspace(1), ptr %slot
  %ti = load ptr, ptr addrspace(1) %ref
  %result = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Base.ti)
  ret i1 %result
}
