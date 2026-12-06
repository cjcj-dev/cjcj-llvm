; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: split-file %s %t
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -filetype=obj %t/aggregate.ll -o %t/aggregate.x86.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -filetype=obj %t/aggregate.ll -o %t/aggregate.a64.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -filetype=obj %t/unaligned.ll -o %t/unaligned.x86.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -filetype=obj %t/unaligned.ll -o %t/unaligned.a64.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -filetype=obj %t/alloca.ll -o %t/alloca.x86.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -filetype=obj %t/alloca.ll -o %t/alloca.a64.o
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/aggregate.ll -o - | FileCheck %s --check-prefixes=X86,AGG
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/aggregate.ll -o - | FileCheck %s --check-prefixes=A64,AGG
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/unaligned.ll -o - | FileCheck %s --check-prefixes=X86U,UNALIGNED
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/unaligned.ll -o - | FileCheck %s --check-prefixes=A64U,UNALIGNED
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/alloca.ll -o - | FileCheck %s --check-prefix=ALLOCA
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu -stop-after=cangjie-stack-pointer-inserter %t/alloca.ll -o - | FileCheck %s --check-prefix=ALLOCA
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu %t/aggregate.ll -o - | FileCheck %s --check-prefix=AGG-DESC
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu %t/aggregate.ll -o - | FileCheck %s --check-prefix=AGG-DESC
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu %t/unaligned.ll -o - | FileCheck %s --check-prefix=UNALIGNED-DESC
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu %t/unaligned.ll -o - | FileCheck %s --check-prefix=UNALIGNED-DESC
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-linux-gnu %t/alloca.ll -o - | FileCheck %s --check-prefix=ALLOCA-DESC
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-linux-gnu %t/alloca.ll -o - | FileCheck %s --check-prefix=ALLOCA-DESC

;--- aggregate.ll

%Entry = type { i64, i64, i32, [12 x i8] }

declare token @llvm.cj.gc.statepoint(...)
declare void @callee()

; A vectorized copy of a pointer-free field starts at byte 20. The word
; loaded through %value can be conservatively tracked by the machine pass.
; AGG-LABEL: name: copy_aggregate
; X86: MOV64mr %stack.0.entry, 1, $noreg, 20,
; A64: STURDi {{.*}}, %stack.0.entry, 20
; AGG-NOT: %stack.0.entry, 20, csr
; AGG: STATEPOINT 0,{{.*}} 2, 0, csr
; The dropped slot clears PreciseStackPtrMap (bit 1) so the runtime scans the
; raw frame instead.
; AGG-DESC: .org .Lmethod_desc.{{.*}}copy_aggregate+{{28|32}}, 0
; AGG-DESC-NEXT: {{\.long|\.word}} 1
define i64 @copy_aggregate(ptr %value) gc "cangjie" {
  %entry = alloca %Entry, align 8
  %field = getelementptr inbounds %Entry, ptr %entry, i64 0, i32 3
  %word = load <8 x i8>, ptr %value, align 4
  store volatile <8 x i8> %word, ptr %field, align 4
  %s = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @callee, i32 0, i32 0)
  %result = load volatile i64, ptr %field, align 4
  ret i64 %result
}

;--- unaligned.ll

declare token @llvm.cj.gc.statepoint(...)
declare void @callee()

; A tracked pointer argument stored with a plain 8-byte store at byte 20 can
; never sit on an 8-byte frame offset, so the slot must be dropped.
; UNALIGNED-LABEL: name: unaligned_word
; X86U: MOV64mr %stack.0.buf, 1, $noreg, 20,
; A64U: STURXi {{.*}}, %stack.0.buf, 20
; UNALIGNED-NOT: %stack.0.buf, 20, csr
; UNALIGNED: STATEPOINT 0,{{.*}} 2, 0, csr
; UNALIGNED-DESC: .org .Lmethod_desc.{{.*}}unaligned_word+{{28|32}}, 0
; UNALIGNED-DESC-NEXT: {{\.long|\.word}} 1
define ptr @unaligned_word(ptr %p) gc "cangjie" {
  %buf = alloca [32 x i8], align 8
  %field = getelementptr inbounds i8, ptr %buf, i64 20
  store volatile ptr %p, ptr %field, align 4
  %s = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @callee, i32 0, i32 0)
  %result = load volatile ptr, ptr %field, align 4
  ret ptr %result
}

;--- alloca.ll

declare token @llvm.cj.gc.statepoint(...)
declare void @callee()

; The tracked slot is at byte zero, but the 12-byte object can otherwise
; be placed on a 4-byte boundary by prologue/epilogue insertion.
; ALLOCA-LABEL: name: weakly_aligned_alloca
; ALLOCA: name: buffer, type: default, offset: 0, size: 12, alignment: 8,
; ALLOCA: STATEPOINT 0,{{.*}} 2, 1, 1, 12, %stack.0.buffer, 0, csr
; The promoted slot keeps the map precise.
; ALLOCA-DESC: .org .Lmethod_desc.{{.*}}weakly_aligned_alloca+{{28|32}}, 0
; ALLOCA-DESC-NEXT: {{\.long|\.word}} 7
define ptr @weakly_aligned_alloca(ptr %p) gc "cangjie" {
  %buffer = alloca [12 x i8], align 4
  store volatile ptr %p, ptr %buffer, align 4
  %s = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @callee, i32 0, i32 0)
  %result = load volatile ptr, ptr %buffer, align 4
  ret ptr %result
}
