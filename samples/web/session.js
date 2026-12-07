// What both samples ask of the sample app's server: the people, and a person's session (the
// service's address and tenant, and the call token the app's server signs). A real app has its own
// sign-in; the kit only needs the token.
export const PEOPLE_READY = fetch('/config').then((answer) => answer.json()).then((config) => {
  people = config.people;
  return people;
});
let people = [];

export async function sessionOf(user) {
  const answer = await fetch(`/session?as=${encodeURIComponent(user)}`, { cache: 'no-store' });
  if (!answer.ok) throw new Error(`no session (${answer.status})`);
  return answer.json();
}

/** The app's key for two people's conversation: its own naming, which its server's `converse` checks. */
export const dmKey = (a, b) => `dm:${[a, b].sort().join(':')}`;

export const nameOf = (id) => people.find((person) => person.id === id)?.name ?? 'Someone';
