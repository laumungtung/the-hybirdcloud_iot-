const http = require("http");

const port = Number(process.env.PORT || 8080);

const server = http.createServer((request, response) => {
  response.writeHead(200, { "Content-Type": "application/json" });
  response.end(JSON.stringify({
    ok: true,
    app: "android-hybird-mutisys-iot",
    path: request.url
  }));
});

server.listen(port, "0.0.0.0", () => {
  console.log(`IoT service listening on port ${port}`);
});
