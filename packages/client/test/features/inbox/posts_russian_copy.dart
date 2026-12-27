import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart'
    show PostsFilter;

// Expected user-facing Russian copy, independent of ARB and generated output.
const ruDraftEyebrow = 'Черновик';
const ruDraftEdited = 'Изменён 2 ч назад';
const ruDraftUntitled = 'Черновик без названия';
const ruDraftContinue = 'Продолжить';
const ruArchivedTag = 'в архиве';
const ruEndedDecember4 = 'Завершён 4 дек.';
const ruOpen = 'Открыть';
const ruView = 'Посмотреть';
const ruClosedMarker = 'закрыт';
const ruForwardedViaJoris = 'переслано: Joris';

const ruActiveEmptyTitle = 'Нет активных постов';
const ruPostsEmpty = <PostsFilter, (String, String?)>{
  PostsFilter.active: (
    ruActiveEmptyTitle,
    'Поделитесь чем-нибудь с людьми, которым доверяете. Посты доступны до 3 дней.',
  ),
  PostsFilter.authored: ('У вас пока нет постов', null),
  PostsFilter.drafts: (
    'Нет черновиков',
    'Здесь появятся посты, сохранённые без публикации.',
  ),
  PostsFilter.archived: (
    'Нет архивных постов',
    'Здесь появятся посты, срок которых истёк.',
  ),
};
