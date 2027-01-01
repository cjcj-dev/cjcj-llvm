; DEFINE: %{triple} =
; DEFINE: %{model} = small
; DEFINE: %{opt} = -O2
; DEFINE: %{profile} = opt -passes=cg-profile -mtriple=%{triple} -S %s -o %t.ll
; DEFINE: %{ir} = FileCheck %s --check-prefix=CGP --input-file=%t.ll --implicit-check-not='!{ptr @{{.*}}, ptr @CJ_MCC_StackCheck' --implicit-check-not='!{ptr @{{.*}}, ptr @llvm.cj'
; DEFINE: %{obj} = llc %{opt} -code-model=%{model} -verify-machineinstrs -filetype=obj %t.ll -o %t.o
; DEFINE: %{edge} = llvm-readobj --cg-profile %t.o | FileCheck %s --check-prefix=EDGE --implicit-check-not=GetCJThreadId --implicit-check-not=cj.get.thread --implicit-check-not=StackCheck
; DEFINE: %{sym} = llvm-nm %t.o | FileCheck %s --check-prefix=SYM --implicit-check-not=GetCJThreadId --implicit-check-not=cj.get.thread --implicit-check-not=StackCheck
; DEFINE: %{check} = %{profile} && %{ir} && %{obj} && %{edge} && %{sym}

; REDEFINE: %{triple} = x86_64-w64-mingw32
; REDEFINE: %{model} = small
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O0
; RUN: %{check}

; REDEFINE: %{triple} = x86_64-unknown-linux-gnu
; REDEFINE: %{model} = small
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O0
; RUN: %{check}

; REDEFINE: %{triple} = x86_64-apple-darwin
; REDEFINE: %{model} = small
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O2
; RUN: %{check}
; REDEFINE: %{model} = large
; REDEFINE: %{opt} = -O0
; RUN: %{check}

; RUN: llc -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s --check-prefixes=ASM,ASM-SYSV
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -code-model=large < %s | FileCheck %s --check-prefixes=ASM,ASM-SYSV
; RUN: llc -mtriple=x86_64-w64-mingw32 < %s | FileCheck %s --check-prefixes=ASM,ASM-WIN

; The Cangjie operations that AsmPrinter expands inline have no runtime symbol.
; CGProfilePass must not record a call edge to one of them: the edge alone would
; add an undefined symbol to the object, which ld.lld rejects for COFF. The edge
; to @ordinary shows that the profile is really emitted.

; CGP: !{ptr @caller, ptr @ordinary, i64 32}

; EDGE:      From: {{_?}}caller
; EDGE-NEXT: To: {{_?}}ordinary
; EDGE-NEXT: Weight: 32

; SYM-DAG: U {{_?}}ordinary
; SYM-DAG: T {{_?}}caller

define i64 @caller() gc "cangjie" !prof !0 {
  call void @CJ_MCC_StackCheck()
  call void @ordinary()
  %id = call i64 @llvm.cj.get.thread.id()
  ret i64 %id
}

define i64 @thread_id() gc "cangjie" !prof !0 {
; ASM-LABEL:     thread_id:
; ASM:           movq 16(%r15), [[ID:%r[a-z0-9]+]]
; ASM-NEXT:      testq [[ID]], [[ID]]
; ASM-NEXT:      je [[DONE:.*cjthread_id_end[0-9]+]]
; ASM-SYSV-NEXT: movq 336([[ID]]), [[ID]]
; ASM-WIN-NEXT:  movq 536([[ID]]), [[ID]]
; ASM-NEXT:      [[DONE]]:
  %id = call i64 @llvm.cj.get.thread.id()
  ret i64 %id
}

define void @statepoint() gc "cangjie" !prof !0 {
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  ret void
}

declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @ordinary()
declare i64 @llvm.cj.get.thread.id()

!llvm.module.flags = !{!1}
!0 = !{!"function_entry_count", i64 32}
!1 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
