export default {
  fetch(request) {
    const u = new URL(request.url);
    return Response.redirect(`https://pingah.pages.dev${u.pathname}${u.search}`, 301);
  }
};
