; RUN: llc -mtriple=x86_64-w64-mingw32 %s -o - | FileCheck %s
; RUN: llc -mtriple=x86_64-pc-windows-msvc %s -o - | FileCheck %s

; On Windows AMD64, X86AsmPrinter::LowerSTATEPOINT may emit a 1-byte WinEH
; post-call NOP before SEH_BeginEpilogue or EH_LABEL. The statepoint stackmap
; label recorded in .cjsm$m must be emitted immediately after callq and BEFORE
; that NOP so the recorded PC matches the hardware return address pushed by
; callq, while the NOP remains inside the EH region / before .seh_startepilogue.

declare void @callee()
declare void @use_ref(ptr addrspace(1))
declare i32 @__gxx_personality_seh0(...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token, i32 immarg, i32 immarg)

; Case 1: gc.statepoint call immediately followed by ret (SEH_BeginEpilogue -> nop).
define void @call_before_epilogue(ptr addrspace(1) %obj) gc "cangjie" {
; CHECK-LABEL: call_before_epilogue:
; CHECK:       callq callee
; CHECK-NEXT:  [[L_CALL:\.Ltmp[0-9]+]]:
; CHECK-NEXT:  nop
; CHECK-NEXT:  .seh_startepilogue
entry:
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) %obj, ptr %a
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 100, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}

; Case 2: gc.statepoint invoke with __gxx_personality_seh0 whose normal block
; immediately enters epilogue (EH_LABEL + SEH_BeginEpilogue -> nop) while
; keeping a live GC root across the call for the unwind path.
define void @invoke_seh0_before_epilogue(ptr addrspace(1) %obj) gc "cangjie" personality ptr @__gxx_personality_seh0 {
; CHECK-LABEL: invoke_seh0_before_epilogue:
; CHECK:       # EH_LABEL
; CHECK-NEXT:  callq callee
; CHECK-NEXT:  [[L_INV_SEH0:\.Ltmp[0-9]+]]:
; CHECK-NEXT:  nop
; CHECK-NEXT:  .Ltmp{{[0-9]+}}: # EH_LABEL
; CHECK-NEXT:  {{.*}}# %normal
; CHECK-NEXT:  .seh_startepilogue
entry:
  %tok = invoke token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 101, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr addrspace(1) %obj)]
          to label %normal unwind label %eh

normal:
  ret void

eh:
  %lp = landingpad token
          cleanup
  %reloc = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %lp, i32 0, i32 0)
  call void @use_ref(ptr addrspace(1) %reloc)
  ret void
}

; Verify the .cjsm$m stackmap entries reference the exact pre-NOP labels.
; CHECK:       .section .cjsm$m,"dr"
; CHECK-LABEL: .Lstack_map.call_before_epilogue:
; CHECK:       .long [[L_CALL]]-call_before_epilogue
; CHECK-LABEL: .Lstack_map.invoke_seh0_before_epilogue:
; CHECK:       .long [[L_INV_SEH0]]-invoke_seh0_before_epilogue
