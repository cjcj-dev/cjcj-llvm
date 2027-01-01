; REQUIRES: aarch64-registered-target, x86-registered-target
; RUN: split-file %s %t
; RUN: llvm-profdata merge %t/counts -o %t.profdata
; RUN: opt -passes=pgo-instr-use -pgo-test-profile-file=%t.profdata %t/input.ll -o %t.bc
; RUN: llc -mtriple=x86_64-linux-gnu -O0 %t.bc -o - | FileCheck %s --check-prefixes=X86,SYSV --implicit-check-not=StackCheck
; RUN: llc -mtriple=aarch64-linux-gnu -O0 %t.bc -o - | FileCheck %s --check-prefix=ARM --implicit-check-not=StackCheck
; RUN: llc -mtriple=aarch64-linux-gnu %t.bc -o - | FileCheck %s --check-prefix=ARM --implicit-check-not=StackCheck
; DEFINE: %{triple} = x86_64-linux-gnu
; DEFINE: %{pipeline} = default<O2>
; DEFINE: %{arch} = X86,SYSV
; DEFINE: %{check} = opt -mtriple=%{triple} -passes='%{pipeline}' %t.bc -o %t.opt.bc && \
; DEFINE:   llc -verify-machineinstrs -code-model=large %t.opt.bc -o - | FileCheck %s --check-prefixes=%{arch} && \
; DEFINE:   llc -verify-machineinstrs -code-model=large -filetype=obj %t.opt.bc -o %t.o && \
; DEFINE:   llvm-readobj --cg-profile --relocations --symbols %t.o | FileCheck %s --check-prefix=OBJ --implicit-check-not=StackCheck --implicit-check-not=cj.get.thread --implicit-check-not=GetCJThreadId
; RUN: %{check}
; REDEFINE: %{triple} = x86_64-w64-mingw32
; REDEFINE: %{arch} = X86,WIN
; REDEFINE: %{pipeline} = lto<O2>
; RUN: %{check}
; REDEFINE: %{triple} = x86_64-apple-darwin
; REDEFINE: %{arch} = X86,SYSV
; REDEFINE: %{pipeline} = thinlto<O2>
; RUN: %{check}
; REDEFINE: %{arch} = ARM
; REDEFINE: %{triple} = aarch64-linux-gnu
; RUN: %{check}
; REDEFINE: %{triple} = arm64-apple-macosx
; REDEFINE: %{pipeline} = lto<O2>
; RUN: %{check}
; REDEFINE: %{triple} = aarch64-w64-mingw32
; REDEFINE: %{pipeline} = default<O2>
; RUN: %{check}

; Exercise symbol resolution and object emission in both LTO backends too.
; DEFINE: %{link} = llvm-lto2 run %t.link.bc -r=%t.link.bc,ordinary, -r=%t.link.bc,CJ_MCC_StackCheck, -r=%t.link.bc,caller,plx -r=%t.link.bc,last_check,plx
; RUN: opt -mtriple=x86_64-linux-gnu %t.bc -o %t.link.bc
; RUN: %{link} -o %t.full
; RUN: opt -mtriple=x86_64-linux-gnu -module-summary %t.bc -o %t.link.bc
; RUN: %{link} -o %t.thin
; RUN: llvm-readobj --cg-profile -r %t.full.0 %t.thin.1 | FileCheck %s --check-prefixes=OBJ,THIN --implicit-check-not=StackCheck --implicit-check-not=cj.get.thread

; A missing relocation alone does not prove that the stack check was expanded:
; dropping the address materialization can leave an indirect call behind.
; X86-LABEL: caller:
; X86-NOT:   callq
; X86:       cmpq 40(%r15), %rsp
; X86-NEXT:  jbe {{.*}}stack.overflow
; X86:       movq 16(%r15), [[ID:%r[a-z0-9]+]]
; X86-NEXT:  testq [[ID]], [[ID]]
; X86-NEXT:  je [[DONE:.*cjthread_id_end[0-9]+]]
; SYSV-NEXT: movq 336([[ID]]), [[ID]]
; WIN-NEXT:  movq 536([[ID]]), [[ID]]
; X86-NEXT:  [[DONE]]:
; X86:       callq {{_?}}CJ_MCC_StackGrowStub
; X86-LABEL: last_check:
; X86:       cmpq 40(%r15), %rsp
; X86:       retq
; ARM-LABEL: caller:
; ARM:       ldr x9, [x28, #40]
; ARM:       b.hi {{.*}}stack.check.end
; ARM:       CJ_MCC_StackGrowStub
; ARM:       ldr [[ID:x[0-9]+]], [x28, #16]
; ARM-NEXT:  cbz [[ID]], [[DONE:.*cjthread_id_end[0-9]+]]
; ARM-NEXT:  ldr [[ID]], {{\[}}[[ID]], #456]
; ARM-NEXT:  [[DONE]]:
; ARM-LABEL: last_check:
; ARM:       ldr x9, [x28, #40]
; ARM:       ret{{$}}

; OBJ:      From: {{_?}}caller
; OBJ-NEXT: To: {{_?}}ordinary
; OBJ-NEXT: Weight: 73
; THIN:      From: caller
; THIN-NEXT: To: ordinary
; THIN-NEXT: Weight: 73

;--- input.ll
declare void @ordinary()
declare void @CJ_MCC_StackCheck() nonlazybind "cj-stack-check"
declare i64 @llvm.cj.get.thread.id()

define i64 @caller() gc "cangjie" {
  call void @CJ_MCC_StackCheck()
  call void @ordinary()
  %id = call i64 @llvm.cj.get.thread.id()
  ret i64 %id
}

; A stack check falls through even if optimization marks the call tail.
define void @last_check() gc "cangjie" {
  tail call void @CJ_MCC_StackCheck()
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"profile"}

;--- counts
:ir
caller
742261418966908927
1
73
last_check
742261418966908927
1
37
