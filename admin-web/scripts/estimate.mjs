// Append a conservative web budget to FRB/scripts/spark-cost.py.
// No analytics, production access, user data or client counters.
for (const [users, iosReads, iosWrites] of [
  [1500, 29212, 1530],
  [2000, 38712, 2030],
]) {
  const sessions = 1,
    dashboardOpens = 4,
    userPages = 4,
    actions = 10,
    supportVisits = 20
  const webReads =
    users +
    Math.ceil(users / 250) * 3 +
    sessions * 45 +
    dashboardOpens * 180 +
    userPages * 30 +
    actions * 20 +
    200
  const supportReads = supportVisits * 10
  const reads = iosReads + webReads + supportReads,
    writes = iosWrites + actions * 4 + supportVisits * 2
  console.log({
    users,
    iosReads,
    webReads,
    supportReads,
    reads,
    writes,
    oneEmptyUrgentCheckPerPerson: reads + users * 4,
    oneUrgentPerPerson: reads + users * 8,
  })
}
