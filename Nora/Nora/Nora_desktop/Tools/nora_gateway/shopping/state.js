'use strict';

function projectShopping(lists, operations) {
  const output = lists.map(list => ({ ...list, items: list.items.map(item => ({ ...item })) }));
  for (const change of operations) {
    const index = output.findIndex(list => list.id === change.list);
    const list = output[index];
    if (change.action === 'create' && !list) {
      output.push({ id: change.list, title: change.title, owner: true, items: [], members: [] });
    } else if (list) {
      if (change.action === 'rename') list.title = change.title;
      if (change.action === 'delete_list') output.splice(index, 1);
      const item = list.items.find(value => value.id === change.item);
      if (change.action === 'add' && !item) {
        list.items.push({ id: change.item, name: change.name, quantity: change.quantity, category: change.category, done: false });
      } else if (item) {
        if (change.action === 'check') item.done = change.done;
        if (change.action === 'remove') list.items = list.items.filter(value => value.id !== change.item);
        if (change.action === 'edit') {
          for (const field of ['name', 'quantity', 'category']) {
            if (field in change) item[field] = change[field];
          }
        }
      }
    }
  }
  return output;
}

if (typeof module !== 'undefined') module.exports = { projectShopping };
