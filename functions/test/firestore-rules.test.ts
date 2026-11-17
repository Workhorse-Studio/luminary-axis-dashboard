import {readFileSync} from "node:fs";
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
  type RulesTestEnvironment,
} from "@firebase/rules-unit-testing";
import {doc, getDoc, setDoc, updateDoc} from "firebase/firestore";
import {afterAll, beforeAll, describe, test} from "vitest";

const emulatorAvailable = process.env.FIRESTORE_EMULATOR_HOST != null;
const rulesSuite = emulatorAvailable ? describe : describe.skip;

rulesSuite("Firestore authorization and invoice immutability", () => {
  let environment: RulesTestEnvironment;

  beforeAll(async () => {
    environment = await initializeTestEnvironment({
      projectId: "demo-axis-temporal-rules",
      firestore: {
        rules: readFileSync("../firestore.rules", "utf8"),
      },
    });
    await environment.withSecurityRulesDisabled(async (context) => {
      const database = context.firestore();
      await setDoc(doc(database, "users/admin"), {role: "admin", name: "Admin"});
      await setDoc(doc(database, "users/teacher"), {
        role: "teacher",
        name: "Teacher",
        classes: ["class-1"],
      });
      await setDoc(doc(database, "users/student"), {
        role: "student",
        name: "Student",
      });
      await setDoc(doc(database, "templates/template-1"), {name: "Math"});
      await setDoc(doc(database, "classes/class-1"), {
        name: "Math",
        students: ["student"],
        attendance: {},
      });
      await setDoc(doc(database, "classes/class-2"), {
        name: "Physics",
        students: ["student"],
        attendance: {},
      });
      await setDoc(doc(database, "global/archives/invoices/issued"), {
        invoiceType: "student",
        amtPayable: 100,
        invoiceStatus: "pendingPayment",
        issuedAt: new Date("2026-08-21T00:00:00Z"),
        issueCount: 1,
      });
      await setDoc(doc(database, "global/archives/invoices/draft"), {
        invoiceType: "student",
        amtPayable: 100,
        invoiceStatus: "pendingBilling",
        issuedAt: null,
        issueCount: 0,
      });
      await setDoc(doc(database, "global/archives/invoices/issued-by-count"), {
        invoiceType: "student",
        amtPayable: 100,
        invoiceStatus: "pendingPayment",
        issueCount: 1,
      });
    });
  });

  afterAll(async () => environment.cleanup());

  test("public onboarding can read templates but cannot read users", async () => {
    const database = environment.unauthenticatedContext().firestore();
    await assertSucceeds(getDoc(doc(database, "templates/template-1")));
    await assertFails(getDoc(doc(database, "users/student")));
  });

  test("public onboarding accepts only bounded submissions", async () => {
    const database = environment.unauthenticatedContext().firestore();
    const valid = {
      studentContactNo: "1",
      studentName: "Student",
      email: "student@example.com",
      parentContactNo: "2",
      parentName: "Parent",
      school: "School",
      address: "Address",
      postalCode: "123456",
      subjectCombi: "Math",
      level: "JC1",
      referralCode: null,
      classes: ["template-1"],
    };
    await assertSucceeds(
      setDoc(doc(database, "global/state/pendingOnboarding/valid"), valid),
    );
    for (const [index, level] of [
      "Secondary 1",
      "Secondary 2",
      "Secondary 3",
      "Secondary 4",
      "Secondary 5",
    ].entries()) {
      await assertSucceeds(setDoc(
        doc(database, `global/state/pendingOnboarding/secondary-${index + 1}`),
        {...valid, level},
      ));
    }
    await assertFails(
      setDoc(doc(database, "global/state/pendingOnboarding/invalid"), {
        ...valid,
        role: "admin",
      }),
    );
    const {level: _level, ...missingLevel} = valid;
    await assertFails(setDoc(
      doc(database, "global/state/pendingOnboarding/missing-level"),
      missingLevel,
    ));
    await assertFails(
      setDoc(doc(database, "global/state/pendingOnboarding/missing-email"), {
        ...valid,
        email: "",
      }),
    );
  });

  test("teacher can update attendance but not the roster", async () => {
    const database = environment.authenticatedContext("teacher").firestore();
    const reference = doc(database, "classes/class-1");
    await assertSucceeds(updateDoc(reference, {attendance: {"21-8-2026": {}}}));
    await assertFails(updateDoc(reference, {students: []}));
  });

  test("teacher cannot record attendance for a class they do not teach", async () => {
    const database = environment.authenticatedContext("teacher").firestore();
    await assertFails(updateDoc(doc(database, "classes/class-2"), {
      attendance: {"21-8-2026": {}},
    }));
    const admin = environment.authenticatedContext("admin").firestore();
    await assertSucceeds(updateDoc(doc(admin, "classes/class-2"), {
      attendance: {"21-8-2026": {}},
    }));
  });

  test("student can read only their own user document", async () => {
    const database = environment.authenticatedContext("student").firestore();
    await assertSucceeds(getDoc(doc(database, "users/student")));
    await assertFails(getDoc(doc(database, "users/admin")));
  });

  test("admin cannot change issued content but may transition its status", async () => {
    const database = environment.authenticatedContext("admin").firestore();
    const issued = doc(database, "global/archives/invoices/issued");
    await assertFails(updateDoc(issued, {amtPayable: 200}));
    await assertSucceeds(
      updateDoc(issued, {
        invoiceStatus: "paymentReceived",
        statusUpdatedAt: new Date("2026-08-24T00:00:00Z"),
      }),
    );
    await assertSucceeds(
      updateDoc(doc(database, "global/archives/invoices/draft"), {
        amtPayable: 200,
      }),
    );
    await assertFails(
      updateDoc(doc(database, "global/archives/invoices/issued-by-count"), {
        amtPayable: 200,
      }),
    );
  });

  test("admin can duplicate an issued invoice as an editable manual draft", async () => {
    const database = environment.authenticatedContext("admin").firestore();
    const copy = doc(database, "global/archives/invoices/copy01");
    await assertSucceeds(
      setDoc(copy, {
        invoiceId: "copy01",
        studentId: "student",
        amtPayable: 100,
        entries: [{amt: 100, desc: "Math Class", qty: 1, rate: 100}],
        terms: "Custom",
        invoiceStatus: "pendingBilling",
        issuedAt: null,
        issueCount: 0,
        isManual: true,
        invoiceKind: "manual",
      }),
    );
    await assertSucceeds(
      updateDoc(copy, {
        amtPayable: 80,
        entries: [{amt: 80, desc: "Math Class", qty: 1, rate: 80}],
        manuallyEditedAt: new Date("2026-09-30T00:00:00Z"),
      }),
    );
    await assertFails(
      updateDoc(doc(database, "global/archives/invoices/issued"), {
        entries: [{amt: 80, desc: "Math Class", qty: 1, rate: 80}],
      }),
    );
  });

  test("teachers cannot duplicate invoices", async () => {
    const database = environment.authenticatedContext("teacher").firestore();
    await assertFails(
      setDoc(doc(database, "global/archives/invoices/teacher-copy"), {
        amtPayable: 100,
        invoiceStatus: "pendingBilling",
      }),
    );
  });
});
