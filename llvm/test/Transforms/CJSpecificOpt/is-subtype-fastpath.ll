; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefixes=IR,IR-X64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=x86_64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-X64
; RUN: opt --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=aarch64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-A64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<Os>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<Oz>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O0>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -cangjie-lto -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=wasm32-unknown-unknown -data-layout=e-m:e-p:32:32-p10:8:8-p20:8:8-i64:64-n32:64-S128 -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s --check-prefix=DIRECT

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@Target.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0
@Other.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0

declare i1 @CJ_MCC_IsSubType(ptr, ptr) #1
declare void @side_yes(i64) #2
declare void @side_no(i64) #2
declare void @may_throw()
declare i32 @__gxx_personality_v0(...)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

; Known non-null superTI feeding a conditional branch threads directly to yes
; without null check or intermediate phi, and updates PHIs in both successors.
; IR-LABEL: define i64 @branch_known_nonnull(
; IR: check:
; IR: %subtype.ne = icmp ne ptr %{{.*}}, @Target.ti
; IR-NEXT: br i1 %subtype.ne, label %subtype.slow, label %yes, !prof [[SUB_PROF:![0-9]+]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr {{(nonnull )?}}@Target.ti)
; IR-NEXT: br i1 %sub, label %yes, label %no
; IR: yes:
; IR-NEXT: %y = phi i64 [ %a, %check ], [ %c, %alt ], [ %a, %subtype.slow ]
; IR: no:
; IR-NEXT: %n = phi i64 [ %b, %subtype.slow ], [ %c, %alt ]
;
; ASM-X64-LABEL: branch_known_nonnull:
; ASM-X64: cmpq
; ASM-X64: je
; ASM-X64: callq CJ_MCC_IsSubType
;
; ASM-A64-LABEL: branch_known_nonnull:
; ASM-A64: cmp
; ASM-A64: b.ne
; ASM-A64: bl CJ_MCC_IsSubType
;
; SKIP-LABEL: define i64 @branch_known_nonnull(
; SKIP-NOT: subtype.slow
; SKIP: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
define i64 @branch_known_nonnull(ptr noundef %ti, i1 %use_alt, i1 %alt_yes, i64 %a, i64 %b, i64 %c) gc "cangjie" {
entry:
  br i1 %use_alt, label %alt, label %check
alt:
  br i1 %alt_yes, label %yes, label %no
check:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  br i1 %sub, label %yes, label %no
yes:
  %y = phi i64 [ %a, %check ], [ %c, %alt ]
  call void @side_yes(i64 %y)
  ret i64 %y
no:
  %n = phi i64 [ %b, %check ], [ %c, %alt ]
  call void @side_no(i64 %n)
  ret i64 %n
}

; Dynamic nullable superTI checks both ti != superTI and superTI == null,
; merging fast true and slow result via phi when not feeding a branch directly.
; IR-LABEL: define i1 @dynamic_nullable_value(
; IR: %subtype.ne = icmp ne ptr %{{.*}}, %{{.*}}
; IR-NEXT: %subtype.super.null = icmp eq ptr %{{.*}}, null
; IR-NEXT: %subtype.need.slow = or i1 %subtype.ne, %subtype.super.null
; IR-NEXT: br i1 %subtype.need.slow, label %subtype.slow, label %subtype.cont, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr %{{.*}})
; IR-NEXT: br label %subtype.cont
; IR: subtype.cont:
; IR-NEXT: %subtype.res = phi i1 [ true, %entry ], [ %sub, %subtype.slow ]
; IR-NEXT: ret i1 %subtype.res
;
; SKIP-LABEL: define i1 @dynamic_nullable_value(
; SKIP-NOT: subtype.slow
; SKIP: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
define i1 @dynamic_nullable_value(ptr noundef %ti, ptr noundef %super) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
  ret i1 %sub
}

; Operand bundles on the slow call are preserved intact.
; IR-LABEL: define i1 @subtype_with_bundle(
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %{{.*}}, ptr {{(nonnull )?}}@Target.ti) [ "deopt"(i32 9) ]
; IR: subtype.cont:
; IR-NEXT: %subtype.res = phi i1 [ true, %entry ], [ %sub, %subtype.slow ]
define i1 @subtype_with_bundle(ptr noundef %ti) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti) [ "deopt"(i32 9) ]
  ret i1 %sub
}

; Per-function optsize skips inline expansion even under -O2.
; IR-LABEL: define i1 @subtype_optsize(
; IR-NOT: subtype.slow
; IR: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
define i1 @subtype_optsize(ptr noundef %ti) optsize gc "cangjie" {
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  ret i1 %sub
}

; Constant same-TypeInfo is still folded away by CJDevirtualOpt with no call.
; IR-LABEL: define i1 @devirt_constant_same(
; IR-NOT: CJ_MCC_IsSubType
; IR-NOT: subtype.slow
; IR: ret i1 true
define i1 @devirt_constant_same() gc "cangjie" {
  %sub = call i1 @CJ_MCC_IsSubType(ptr @Target.ti, ptr @Target.ti)
  ret i1 %sub
}

; P0/P1 regression: nonnull without noundef can be poison; freeze(poison) may
; yield null, so both freeze AND null check must be emitted.
; IR-LABEL: define i1 @nonnull_no_noundef(
; IR: %subtype.ti = freeze ptr %ti
; IR-NEXT: %subtype.super = freeze ptr %super
; IR-NEXT: %subtype.ne = icmp ne ptr %subtype.ti, %subtype.super
; IR-NEXT: %subtype.super.null = icmp eq ptr %subtype.super, null
; IR-NEXT: %subtype.need.slow = or i1 %subtype.ne, %subtype.super.null
; IR-NEXT: br i1 %subtype.need.slow, label %subtype.slow, label %subtype.cont, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %subtype.ti, ptr %subtype.super)
define i1 @nonnull_no_noundef(ptr %ti, ptr nonnull %super) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
  ret i1 %sub
}

; P0/P1 regression: gep inbounds on nullable/out-of-bounds base can be poison;
; freeze(poison) may yield null, so both freeze AND null check must be emitted.
; IR-LABEL: define i1 @gep_inbounds_super(
; IR: %super = getelementptr inbounds i8, ptr %base, i64 8
; IR-NEXT: %subtype.super = freeze ptr %super
; IR-NEXT: %subtype.ne = icmp ne ptr %ti, %subtype.super
; IR-NEXT: %subtype.super.null = icmp eq ptr %subtype.super, null
; IR-NEXT: %subtype.need.slow = or i1 %subtype.ne, %subtype.super.null
; IR-NEXT: br i1 %subtype.need.slow, label %subtype.slow, label %subtype.cont, !prof [[SUB_PROF]]
define i1 @gep_inbounds_super(ptr noundef %ti, ptr %base) gc "cangjie" {
entry:
  %super = getelementptr inbounds i8, ptr %base, i64 8
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr %super)
  ret i1 %sub
}

; Same nullable operand (TI == SuperTI): emit a single freeze reused for both
; operands and check only nullness (no redundant icmp ne %x, %x).
; IR-LABEL: define i1 @same_operand_nullable(
; IR: %subtype.ti = freeze ptr %p
; IR-NOT: %subtype.super = freeze
; IR-NOT: %subtype.ne = icmp ne
; IR-NEXT: %subtype.super.null = icmp eq ptr %subtype.ti, null
; IR-NEXT: br i1 %subtype.super.null, label %subtype.slow, label %subtype.cont, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %subtype.ti, ptr %subtype.ti)
define i1 @same_operand_nullable(ptr %p) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %p, ptr %p)
  ret i1 %sub
}

; Self-loop where TrueBB == OrigBB: branch threading keeps SSA valid.
; IR-LABEL: define i64 @self_loop_true(
; IR: loop:
; IR: %i = phi i64
; IR: %subtype.ne = icmp ne ptr %ti, @Target.ti
; IR-NEXT: br i1 %subtype.ne, label %subtype.slow, label %loop, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
; IR: br i1 %sub, label %loop, label %exit
define i64 @self_loop_true(ptr noundef %ti, i64 %init) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ %init, %entry ], [ %next, %loop ]
  call void @side_yes(i64 %i)
  %next = add i64 %i, 1
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  br i1 %sub, label %loop, label %exit
exit:
  %res = phi i64 [ %next, %loop ]
  ret i64 %res
}

; Self-loop where FalseBB == OrigBB: branch threading updates loop PHI to slow BB.
; IR-LABEL: define i64 @self_loop_false(
; IR: loop:
; IR: %i = phi i64
; IR: %subtype.ne = icmp ne ptr %ti, @Target.ti
; IR-NEXT: br i1 %subtype.ne, label %subtype.slow, label %exit, !prof [[SUB_PROF]]
; IR: subtype.slow:
; IR-NEXT: %sub = {{(tail )?}}call i1 @CJ_MCC_IsSubType(ptr %ti, ptr {{(nonnull )?}}@Target.ti)
; IR: br i1 %sub, label %exit, label %loop
define i64 @self_loop_false(ptr noundef %ti, i64 %init) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ %init, %entry ], [ %next, %loop ]
  call void @side_no(i64 %i)
  %next = add i64 %i, 1
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  br i1 %sub, label %exit, label %loop
exit:
  %res = phi i64 [ %next, %loop ]
  ret i64 %res
}

; Multiple IsSubType calls in the same basic block are both expanded cleanly.
; IR-LABEL: define i1 @two_calls_one_bb(
; IR: %subtype.ne = icmp ne ptr %ti1, @Target.ti
; IR: subtype.slow:
; IR: call i1 @CJ_MCC_IsSubType(ptr %ti1, ptr {{(nonnull )?}}@Target.ti)
; IR: subtype.cont:
; IR: %subtype.ne{{[0-9]+}} = icmp ne ptr %ti2, @Other.ti
; IR: subtype.slow{{[0-9]+}}:
; IR: call i1 @CJ_MCC_IsSubType(ptr %ti2, ptr {{(nonnull )?}}@Other.ti)
define i1 @two_calls_one_bb(ptr noundef %ti1, ptr noundef %ti2) gc "cangjie" {
entry:
  %s1 = call i1 @CJ_MCC_IsSubType(ptr %ti1, ptr @Target.ti)
  %s2 = call i1 @CJ_MCC_IsSubType(ptr %ti2, ptr @Other.ti)
  %both = and i1 %s1, %s2
  ret i1 %both
}

; Degenerate branch (TrueBB == FalseBB) falls back to SplitBlockAndInsertIfThen
; + PHI instead of branch threading.
; DIRECT-LABEL: define void @degenerate_branch(
; DIRECT: %subtype.ne = icmp ne ptr %ti, @Target.ti
; DIRECT-NEXT: br i1 %subtype.ne, label %subtype.slow, label %subtype.cont
; DIRECT: subtype.slow:
; DIRECT-NEXT: %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
; DIRECT-NEXT: br label %subtype.cont
; DIRECT: subtype.cont:
; DIRECT-NEXT: %subtype.res = phi i1 [ true, %entry ], [ %sub, %subtype.slow ]
; DIRECT-NEXT: br i1 %subtype.res, label %same, label %same
define void @degenerate_branch(ptr noundef %ti) gc "cangjie" {
entry:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  br i1 %sub, label %same, label %same
same:
  call void @side_yes(i64 1)
  ret void
}

; Function with invoke @llvm.experimental.gc.statepoint (and no gc.relocate)
; must be skipped by hasStatepointOrRelocate.
; DIRECT-LABEL: define i1 @invoke_statepoint_skip(
; DIRECT-NOT: subtype.slow
; DIRECT: %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
define i1 @invoke_statepoint_skip(ptr noundef %ti) gc "cangjie" personality ptr @__gxx_personality_v0 {
entry:
  %tok = invoke token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @may_throw, i32 0, i32 0, i32 0, i32 0)
          to label %cont unwind label %lpad
cont:
  %sub = call i1 @CJ_MCC_IsSubType(ptr %ti, ptr @Target.ti)
  ret i1 %sub
lpad:
  %lp = landingpad { ptr, i32 }
          cleanup
  resume { ptr, i32 } %lp
}

; IR-X64-DAG: [[SUB_PROF]] = !{!"branch_weights", i32 1, i32 8}

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind readnone willreturn "cj-runtime" "gc-leaf-function" }
attributes #2 = { nounwind "gc-leaf-function" }
