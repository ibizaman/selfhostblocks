// Makes each title a link to its own anchor.
document.addEventListener('DOMContentLoaded', (event) => {
    document.querySelectorAll('h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]').forEach((heading) => {
        const link = document.createElement('a');
        link.className = 'heading-link';
        link.href = '#' + heading.id;
        link.append(...heading.childNodes);
        heading.append(link);
    });
});
