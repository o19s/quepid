// A minimal mapper for the test plugin's search engine: { total, items: [{ id, title }] }.
numberOfResultsMapper = function (data) {
  return data.total;
};

docsMapper = function (data) {
  return data.items.map(function (item) {
    return Object.assign({ fields: item }, item, { id: String(item.id) });
  });
};
