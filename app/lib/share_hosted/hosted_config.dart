const shareHostOrigin = 'https://go.chimneys.ai';

const legacyShareHostOrigin = 'https://go.dshtui.com';

String currentShareHostOrigin(String origin) => origin == legacyShareHostOrigin ? shareHostOrigin : origin;
